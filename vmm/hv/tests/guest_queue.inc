/*
 * guest_queue.h's code, included once by each transport's testvm.c, which says before it: GUEST_ADDR(a), the address a
 * descriptor holds for offset A of vm_ram; GUEST_NOTIFY(q), the write that tells the device of queue Q; and, for indirect
 * descriptors, GVQ_TABLE, the entries of a queue's table.
 */

static uint8_t table[65521 * 2];

static void
pattern_init(void)
{
	uint32_t x = 12345;

	for (int i = 0; i < 65521; i++) {
		x ^= x << 13; x ^= x >> 17; x ^= x << 5;
		table[i] = table[i + 65521] = (uint8_t)x;
	}
}

bool
gvq_add(struct gvq *q, const struct gseg *seg, int n, void *token)
{
	uint16_t head = q->free_head, i = head, extra = 0;

	if (n > q->nr_free)
		return (false);
#ifdef GVQ_TABLE
	struct gseg one;

	if (q->indirect != 0 && n > 1) {
		uint64_t at = q->indirect + (uint64_t)head * GVQ_TABLE * 16;
		struct virtio_desc *t = (void *)(vm_ram + at);

		CHECK(n <= GVQ_TABLE);
		for (int k = 0; k < n; k++)
			t[k] = (struct virtio_desc) { GUEST_ADDR(seg[k].addr), seg[k].len,
				(uint16_t)((seg[k].write ? VRING_DESC_F_WRITE : 0) |
				(k + 1 < n ? VRING_DESC_F_NEXT : 0)), (uint16_t)(k + 1) };
		one = (struct gseg) { at, (uint32_t)n * 16, false };
		seg = &one;
		n = 1;
		extra = VRING_DESC_F_INDIRECT;
	}
#endif
	for (int k = 0; k < n; k++) {
		uint16_t next = q->desc[i].vd_next;

		q->desc[i].vd_addr = GUEST_ADDR(seg[k].addr);
		q->desc[i].vd_len = seg[k].len;
		q->desc[i].vd_flags = (uint16_t)((seg[k].write ? VRING_DESC_F_WRITE : 0) |
			(k + 1 < n ? VRING_DESC_F_NEXT : 0) | extra);
		i = next;
	}
	q->free_head = i;
	q->nr_free = (uint16_t)(q->nr_free - n);
	q->token[head] = token;
	q->avail->va_ring[q->avail_idx % q->size] = head;
	q->avail_idx++;
	__atomic_store_n(&q->avail->va_idx, q->avail_idx, __ATOMIC_RELEASE);
	return (true);
}

void
gvq_kick(struct gvq *q)
{
	__atomic_thread_fence(__ATOMIC_SEQ_CST);
	if (__atomic_load_n(&q->used->vu_flags, __ATOMIC_RELAXED) & VRING_USED_F_NO_NOTIFY)
		return;
	GUEST_NOTIFY(q);
}

bool
gvq_pending(struct gvq *q)
{
	return (__atomic_load_n(&q->used->vu_idx, __ATOMIC_ACQUIRE) != q->last_used);
}

void *
gvq_get(struct gvq *q, uint32_t *len)
{
	uint16_t head, i, n = 1;

	if (!gvq_pending(q))
		return (NULL);
	head = (uint16_t)q->used->vu_ring[q->last_used % q->size].vu_idx;
	*len = q->used->vu_ring[q->last_used % q->size].vu_tlen;
	q->last_used++;
	CHECK(head < q->size && q->token[head] != NULL);
	for (i = head; q->desc[i].vd_flags & VRING_DESC_F_NEXT; i = q->desc[i].vd_next)
		n++;
	q->desc[i].vd_next = q->free_head;
	q->free_head = head;
	q->nr_free = (uint16_t)(q->nr_free + n);
	void *t = q->token[head];
	q->token[head] = NULL;
	return (t);
}

void
gvq_intr(struct gvq *q, bool on)
{
	__atomic_store_n(&q->avail->va_flags, on ? 0 : VRING_AVAIL_F_NO_INTERRUPT,
			 __ATOMIC_RELAXED);
	if (on)
		__atomic_thread_fence(__ATOMIC_SEQ_CST);
}

/* Odds and ends */

void msleep(int ms) { usleep((useconds_t)ms * 1000); }

void
pattern(uint32_t seed, uint64_t off, void *buf, size_t len)
{
	while (len > 0) {
		size_t at = (off + seed) % 65521, c = min(len, (size_t)65521);

		memcpy(buf, table + at, c);
		buf = (char *)buf + c;
		off += c;
		len -= c;
	}
}

bool
pattern_ok(uint32_t seed, uint64_t off, const void *buf, size_t len)
{
	while (len > 0) {
		size_t at = (off + seed) % 65521, c = min(len, (size_t)65521);

		if (memcmp(buf, table + at, c) != 0)
			return (false);
		buf = (const char *)buf + c;
		off += c;
		len -= c;
	}
	return (true);
}
