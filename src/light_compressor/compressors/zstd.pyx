from zstandard._cffi import ffi, lib

from light_compressor.common.levels import DEFAULT_COMPRESSION


cdef class ZSTDCompressor:

    def __init__(self, short compression_level=DEFAULT_COMPRESSION):
        self.context = lib.ZSTD_createCCtx()
        self._null = ffi.NULL

        if self.context == self._null:
            raise MemoryError("Failed to create ZSTD context")

        self.compression_level = compression_level
        self.decompressed_size = 0
        self._out_capacity = lib.ZSTD_CStreamOutSize()

        self._out_buffer = ffi.new(
            "char[]",
            self._out_capacity,
        )

        self._out_buf_struct = ffi.new(
            "ZSTD_outBuffer *",
            {
                "dst": self._out_buffer,
                "size": self._out_capacity,
                "pos": 0,
            },
        )

        self._in_buf_struct = ffi.new(
            "ZSTD_inBuffer *",
            {
                "src": self._null,
                "size": 0,
                "pos": 0,
            },
        )

        self._src_buffer = None

        remaining = lib.ZSTD_CCtx_setParameter(
            self.context,
            lib.ZSTD_c_compressionLevel,
            self.compression_level,
        )

        if lib.ZSTD_isError(remaining):
            self._cleanup()
            raise ValueError(
                f"ZSTD parameter error: "
                f"{ffi.string(lib.ZSTD_getErrorName(remaining))}"
            )

    cdef inline void _reset_in_buffer(self, memoryview data):
        """Setup input buffer."""

        self._src_buffer = ffi.from_buffer(data)

        self._in_buf_struct.src = self._src_buffer
        self._in_buf_struct.size = data.nbytes
        self._in_buf_struct.pos = 0

    cdef inline bytes _compress_chunk(
        self,
        int operation,
        size_t* remaining,
    ):
        """Compress current input buffer."""

        self._out_buf_struct.pos = 0

        remaining[0] = lib.ZSTD_compressStream2(
            self.context,
            self._out_buf_struct,
            self._in_buf_struct,
            operation,
        )

        if lib.ZSTD_isError(remaining[0]):
            raise ValueError(
                f"ZSTD error: "
                f"{ffi.string(lib.ZSTD_getErrorName(remaining[0]))}"
            )

        if self._out_buf_struct.pos == 0:
            return b""

        return bytes(
            ffi.buffer(
                self._out_buffer,
                self._out_buf_struct.pos,
            )
        )

    cdef inline bytes _compress_empty(self):
        """Compress empty data."""

        cdef size_t size = lib.ZSTD_compressBound(0)
        cdef object out_buf = ffi.new("char[]", size)
        cdef size_t compressed_size

        compressed_size = lib.ZSTD_compress(
            out_buf,
            size,
            self._null,
            0,
            self.compression_level,
        )

        if lib.ZSTD_isError(compressed_size):
            raise ValueError(
                f"Empty compression error: "
                f"{ffi.string(lib.ZSTD_getErrorName(compressed_size))}"
            )

        return bytes(
            ffi.buffer(out_buf, compressed_size)
        )

    def send_chunks(self, object bytes_data):
        """Generate compressed chunks."""

        cdef object iterator = iter(bytes_data)
        cdef object data_chunk
        cdef memoryview chunk
        cdef bytes compressed
        cdef size_t remaining
        cdef bint has_data = False

        self.decompressed_size = 0

        try:
            for data_chunk in iterator:
                has_data = True

                self.decompressed_size += len(data_chunk)
                chunk = memoryview(data_chunk)

                self._reset_in_buffer(chunk)

                while self._in_buf_struct.pos < self._in_buf_struct.size:
                    compressed = self._compress_chunk(
                        lib.ZSTD_e_continue,
                        &remaining,
                    )

                    if compressed:
                        yield compressed

            if not has_data:
                yield self._compress_empty()
                return

            # Finalize compression.

            self._in_buf_struct.src = self._null
            self._in_buf_struct.size = 0
            self._in_buf_struct.pos = 0
            self._src_buffer = None

            while True:
                compressed = self._compress_chunk(
                    lib.ZSTD_e_end,
                    &remaining,
                )

                if compressed:
                    yield compressed

                if remaining == 0:
                    break

        finally:
            self._cleanup()

    cdef inline void _cleanup(self):
        """Release compression context."""

        if self.context != self._null:
            lib.ZSTD_freeCCtx(self.context)
            self.context = self._null

    def __dealloc__(self):
        self._cleanup()
