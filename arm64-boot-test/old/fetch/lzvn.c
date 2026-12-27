#include <stddef.h>
#include <stdint.h>
#include <string.h>

/* An LZVN stream as macOS keeps files in: no end mark, it stops when OUT is full. Returns the bytes written. */
size_t lzvn(uint8_t *out, size_t size, const uint8_t *s, size_t n)
{
	size_t o = 0, p = 0, d = 0;

	while (o < size && p < n) {
		uint8_t c = s[p];
		size_t l = 0, m = 0, h = 1;

		if (c == 0x0e || c == 0x16) {
			p++;
			continue;
		}
		if (c == 0x06)
			break;
		if (c >= 0xf0) {
			if (c == 0xf0) {
				if (p + 1 >= n)
					break;
				m = s[p + 1] + 16, h = 2;
			} else
				m = c & 15;
		} else if (c >= 0xe0) {
			if (c == 0xe0) {
				if (p + 1 >= n)
					break;
				l = s[p + 1] + 16, h = 2;
			} else
				l = c & 15;
		} else if (c >= 0xa0 && c < 0xc0) {
			if (p + 2 >= n)
				break;
			l = c >> 3 & 3;
			m = ((c & 7) << 2 | (s[p + 1] & 3)) + 3;
			d = (s[p + 1] | s[p + 2] << 8) >> 2;
			h = 3;
		} else if ((c & 0xf0) == 0x70 || (c & 0xf0) == 0xd0) {
			return 0;
		} else {
			l = c >> 6;
			m = (c >> 3 & 7) + 3;
			if ((c & 7) == 7) {
				if (p + 2 >= n)
					break;
				d = s[p + 1] | s[p + 2] << 8, h = 3;
			} else if ((c & 7) != 6) {
				if (p + 1 >= n)
					break;
				d = (c & 7) << 8 | s[p + 1], h = 2;
			} else if (c < 0x40)
				return 0;
		}
		p += h;
		if (l > n - p)
			l = n - p;
		if (l > size - o)
			l = size - o;
		memcpy(out + o, s + p, l);
		o += l, p += l;
		if (m && (!d || d > o))
			return 0;
		for (; m && o < size; m--, o++)
			out[o] = out[o - d];
	}
	return o;
}
