/* From here on: what replaces the end of ../../open/uvm_crypto.c for xnu-6153, whose table of functions is shorter. */

static int
rng_generate(__unused struct ccrng_state *rng, size_t outlen, void *out)
{
	uvm_random(out, outlen);
	return 0;
}

static struct ccrng_state uvm_rng = {
	.generate = rng_generate,
};

static struct ccrng_state *
rng_get(int *error)
{
	if (error != NULL) {
		*error = 0;
	}
	return &uvm_rng;
}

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
	.ccaes_ctr_crypt = &uvm_aes_ctr,
	.ccaes_xts_encrypt = &uvm_aes_xts_encrypt,
	.ccaes_xts_decrypt = &uvm_aes_xts_decrypt,
	.ccaes_gcm_encrypt = &uvm_aes_gcm_encrypt,
	.ccaes_gcm_decrypt = &uvm_aes_gcm_decrypt,
	.ccgcm_init_with_iv_fn = gcm_init_with_iv,
	.ccgcm_inc_iv_fn = gcm_inc_iv,

	.ccchacha20poly1305_fns = &uvm_ccp_fns,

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
	.ccpad_cts3_encrypt_fn = cts3_encrypt,
	.ccpad_cts3_decrypt_fn = cts3_decrypt,

	.ccrng_fn = rng_get,

	.ccrsa_make_pub_fn = rsa_make_pub_stub,
	.ccrsa_verify_pkcs1v15_fn = rsa_verify_stub,
};

void
uvm_crypto_register(void)
{
	aes_build_tables();
	if (register_crypto_functions(&uvm_functions) != 0) {
		panic("uvm_crypto: crypto functions already registered");
	}
}
