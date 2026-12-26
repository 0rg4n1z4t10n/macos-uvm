// macOS's libcompression, as far as uvm uses it.
#pragma once
#include <stddef.h>
#include <stdint.h>

#pragma clang assume_nonnull begin
typedef enum { COMPRESSION_LZ4 = 0x100, COMPRESSION_ZLIB = 0x205, COMPRESSION_LZMA = 0x306 } compression_algorithm;
typedef enum { COMPRESSION_STREAM_ENCODE = 0, COMPRESSION_STREAM_DECODE = 1 } compression_stream_operation;
typedef enum { COMPRESSION_STREAM_FINALIZE = 1 } compression_stream_flags;
typedef enum { COMPRESSION_STATUS_ERROR = -1, COMPRESSION_STATUS_OK = 0, COMPRESSION_STATUS_END = 1 } compression_status;
typedef struct {
  uint8_t *dst_ptr;
  size_t dst_size;
  const uint8_t *src_ptr;
  size_t src_size;
  void *_Nullable state;
} compression_stream;
compression_status compression_stream_init(compression_stream *stream, compression_stream_operation operation, compression_algorithm algorithm);
compression_status compression_stream_process(compression_stream *stream, int flags);
compression_status compression_stream_destroy(compression_stream *stream);
size_t compression_decode_buffer(uint8_t *to, size_t to_size, const uint8_t *from, size_t from_size, void *_Nullable scratch, compression_algorithm algorithm);
#pragma clang assume_nonnull end
