#pragma mark Calls that 2013's kernel has inline

int
cccbc_init(const struct ccmode_cbc *cbc, cccbc_ctx *ctx, size_t key_nbytes, const void *key)
{
	return cbc->init(cbc, ctx, key_nbytes, key);
}

int
cccbc_set_iv(const struct ccmode_cbc *cbc, cccbc_iv *to, const void *iv)
{
	if (iv != NULL) {
		memcpy(to, iv, cbc->block_size);
	} else {
		bzero(to, cbc->block_size);
	}
	return 0;
}

int
cccbc_update(const struct ccmode_cbc *cbc, const cccbc_ctx *ctx, cccbc_iv *iv, size_t nblocks, const void *in, void *out)
{
	return cbc->cbc(ctx, iv, nblocks, in, out);
}

#pragma mark Registration

static struct crypto_functions uvm_functions = {
	.ccdigest_init_fn = digest_init,
	.ccdigest_update_fn = digest_update,
	.ccdigest_final_fn = digest_final,
	.ccdigest_fn = digest_oneshot,
	.ccmd5_di = &uvm_md5_di,
	.ccsha1_di = &uvm_sha1_di,
	.ccsha256_di = &uvm_sha256_di,
	.ccsha384_di = &uvm_sha384_di,
	.ccsha512_di = &uvm_sha512_di,
	.cchmac_init_fn = hmac_init,
	.cchmac_update_fn = hmac_update,
	.cchmac_final_fn = hmac_final,
	.cchmac_fn = hmac_oneshot,
	.ccaes_ecb_encrypt = &uvm_aes_ecb_encrypt,
	.ccaes_ecb_decrypt = &uvm_aes_ecb_decrypt,
	.ccaes_cbc_encrypt = &uvm_aes_cbc_encrypt,
	.ccaes_cbc_decrypt = &uvm_aes_cbc_decrypt,
	.ccaes_xts_encrypt = &uvm_aes_xts_encrypt,
	.ccaes_xts_decrypt = &uvm_aes_xts_decrypt,
	.ccdes_ecb_encrypt = &uvm_des_ecb,
	.ccdes_ecb_decrypt = &uvm_des_ecb,
	.ccdes_cbc_encrypt = &uvm_des_cbc,
	.ccdes_cbc_decrypt = &uvm_des_cbc,
	.cctdes_ecb_encrypt = &uvm_des_ecb,
	.cctdes_ecb_decrypt = &uvm_des_ecb,
	.cctdes_cbc_encrypt = &uvm_des_cbc,
	.cctdes_cbc_decrypt = &uvm_des_cbc,
	.ccdes_key_is_weak_fn = des_key_is_weak,
	.ccdes_key_set_odd_parity_fn = des_key_set_odd_parity,
};

__attribute__((constructor)) static void
uvm_crypto_start(void)
{
	aes_build_tables();
	register_crypto_functions(&uvm_functions);
}
