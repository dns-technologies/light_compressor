cdef class ZSTDCompressor:
    cdef:
        public short compression_level
        public object context
        public unsigned long long decompressed_size
        object _out_buffer
        object _out_buf_struct
        object _in_buf_struct
        object _src_buffer
        object _null
        size_t _out_capacity

    cdef void _reset_in_buffer(self, memoryview data)
    cdef bytes _compress_chunk(self, int operation, size_t* remaining)
    cdef bytes _compress_empty(self)
    cdef void _cleanup(self)
