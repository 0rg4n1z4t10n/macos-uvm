/* uvm_trust.c: permissive stand-ins for the AMFI, AppleImage4 and CoreTrust interfaces. */
#include <string.h>
#include <sys/errno.h>
#include <mach/kern_return.h>
#include <kern/debug.h>
#include <kern/kalloc.h>
#include <kern/startup.h>
#include <libkern/libkern.h>
#include <libkern/amfi/amfi.h>
#include <libkern/coretrust/coretrust.h>
#include <libkern/img4/interface.h>
#include "uvm_crypto.h"

#pragma mark Entitlements

/* Entitlements that restrict their holder or switch on special handling. */
static const char *const restricting_entitlements[] = {
	"com.apple.private.pac.exception",
	"com.apple.private.personas.no.propagate",
	"com.apple.private.security.only-bootkc-management",
};

static const char *const refused_prefixes[] = {
	"com.apple.developer.",
	"com.apple.security.",
};

static kern_return_t
entitlement_verdict(const char *name)
{
	for (size_t i = 0; i < sizeof(refused_prefixes) / sizeof(refused_prefixes[0]); i++) {
		if (strncmp(name, refused_prefixes[i], strlen(refused_prefixes[i])) == 0) {
			return KERN_DENIED;
		}
	}
	for (size_t i = 0; i < sizeof(restricting_entitlements) / sizeof(restricting_entitlements[0]); i++) {
		if (strcmp(name, restricting_entitlements[i]) == 0) {
			return KERN_DENIED;
		}
	}
	return KERN_SUCCESS;
}

static kern_return_t
ent_adjust_with_monitor(__unused void *os_entitlements, __unused const CEQueryContext_t ce_ctx,
    __unused const void *monitor_sig_obj, __unused const char *identity,
    __unused const uint32_t code_signing_flags)
{
	return KERN_SUCCESS;
}

static kern_return_t
ent_adjust_without_monitor(__unused void *os_entitlements, __unused struct cs_blob *blob)
{
	return KERN_SUCCESS;
}

static kern_return_t
ent_query_boolean(__unused const void *os_entitlements, const char *name)
{
	return entitlement_verdict(name);
}

static kern_return_t
ent_query_boolean_proc(__unused const proc_t proc, const char *name)
{
	return entitlement_verdict(name);
}

static kern_return_t
ent_query_string(__unused const void *os_entitlements, const char *name,
    __unused const char *value)
{
	return entitlement_verdict(name);
}

static kern_return_t
ent_query_string_proc(__unused const proc_t proc, const char *name,
    __unused const char *value)
{
	return entitlement_verdict(name);
}

static kern_return_t
ent_copy_object(__unused const void *os_entitlements, __unused const char *name,
    void **object)
{
	*object = NULL;
	return KERN_NOT_FOUND;
}

static kern_return_t
ent_copy_object_proc(__unused const proc_t proc, __unused const char *name,
    void **object)
{
	*object = NULL;
	return KERN_NOT_FOUND;
}

static void
ent_invalidate(__unused void *osentitlements)
{
}

static void *
ent_as_dict(__unused void *osentitlements)
{
	return NULL;
}

static CEError_t
ent_ce_query(__unused void *osentitlements, __unused uint8_t cdhash[CS_CDHASH_LEN],
    __unused CEQuery_t query, __unused size_t length)
{
	return amfi->CoreEntitlements.kQueryCannotBeSatisfied;
}

static bool
ent_get_transmuted(__unused void *osentitlements, __unused const CS_GenericBlob **blob)
{
	return false;
}

static bool
ent_get_xml(__unused void *osentitlements, __unused CS_GenericBlob **blob)
{
	return false;
}

static bool
get_profile_exemptions(__unused const uint8_t **profile, __unused size_t *length)
{
	return false;
}

static bool
get_udid(__unused const uint8_t **udid, __unused size_t *length)
{
	return false;
}

static void *
query_context_to_object(__unused CEQueryContext_t ctx)
{
	return NULL;
}

#pragma mark Trust caches

static const TCReturn_t tc_success = { .error = kTCReturnSuccess };
static const TCReturn_t tc_not_found = { .error = kTCReturnNotFound };
static const TCReturn_t tc_error = { .error = kTCReturnError };

static TCReturn_t
tc_load_module(__unused TrustCacheRuntime_t *runtime, const TCType_t type,
    TrustCache_t *cache, const uintptr_t data, const size_t size)
{
	cache->next = NULL;
	cache->module = (const uint8_t *)data;
	cache->moduleSize = size;
	cache->type = type;
	return tc_success;
}

static TCReturn_t
tc_load(__unused TrustCacheRuntime_t *runtime, __unused TCType_t type,
    __unused TrustCache_t *cache, __unused const uintptr_t payload,
    __unused const size_t payload_size, __unused const uintptr_t manifest,
    __unused const size_t manifest_size)
{
	return tc_error;
}

static TCReturn_t
tc_query(__unused const TrustCacheRuntime_t *runtime, __unused TCQueryType_t type,
    __unused const uint8_t cdhash[kTCEntryHashSize], TrustCacheQueryToken_t *token)
{
	if (token != NULL) {
		token->trustCache = NULL;
		token->trustCacheEntry = NULL;
	}
	return tc_not_found;
}

static TCReturn_t
tc_get_capabilities(__unused const TrustCache_t *cache, TCCapabilities_t *capabilities)
{
	*capabilities = kTCCapabilityNone;
	return tc_success;
}

static TCReturn_t
tc_token_type(__unused const TrustCacheQueryToken_t *token, TCType_t *type)
{
	*type = kTCTypeInvalid;
	return tc_not_found;
}

static TCReturn_t
tc_token_capabilities(__unused const TrustCacheQueryToken_t *token, TCCapabilities_t *capabilities)
{
	*capabilities = kTCCapabilityNone;
	return tc_not_found;
}

static TCReturn_t
tc_token_hash_type(__unused const TrustCacheQueryToken_t *token, uint8_t *hash_type)
{
	*hash_type = 0;
	return tc_not_found;
}

static TCReturn_t
tc_token_flags(__unused const TrustCacheQueryToken_t *token, uint64_t *flags)
{
	*flags = 0;
	return tc_not_found;
}

static TCReturn_t
tc_token_category(__unused const TrustCacheQueryToken_t *token, uint8_t *category)
{
	*category = 0;
	return tc_not_found;
}

static TCReturn_t
tc_construct_invalid(TrustCache_t *cache, const uint8_t *module, size_t size)
{
	cache->next = NULL;
	cache->module = module;
	cache->moduleSize = size;
	cache->type = kTCTypeInvalid;
	return tc_success;
}

static TCReturn_t
tc_check_uuid(__unused const TrustCacheRuntime_t *runtime,
    __unused const uint8_t uuid[kUUIDSize], const TrustCache_t **found)
{
	if (found != NULL) {
		*found = NULL;
	}
	return tc_not_found;
}

static TCReturn_t
tc_extract_module(__unused TrustCache_t *cache, __unused const uint8_t *data,
    __unused size_t size)
{
	return tc_error;
}

static TCReturn_t
tc_get_module(const TrustCache_t *cache, const uint8_t **module, size_t *size)
{
	*module = cache->module;
	*size = cache->moduleSize;
	return tc_success;
}

static TCReturn_t
tc_get_uuid(__unused const TrustCache_t *cache, uint8_t uuid[kUUIDSize])
{
	memset(uuid, 0, kUUIDSize);
	return tc_error;
}

static const uint8_t ce_errors[7];
#define UVM_CE_ERROR(n) ((CEError_t)(const void *)&ce_errors[n])

static const amfi_t uvm_amfi = {
	.OSEntitlements_invalidate = ent_invalidate,
	.OSEntitlements_asdict = ent_as_dict,
	.OSEntitlements_query = ent_ce_query,
	.OSEntitlements_get_transmuted = ent_get_transmuted,
	.OSEntitlements_get_xml = ent_get_xml,
	.CoreEntitlements = {
		.version = CE_BRIDGE_STRUCT_VERSION,
		.kNoError = UVM_CE_ERROR(0),
		.kAPIMisuse = UVM_CE_ERROR(1),
		.kInvalidArgument = UVM_CE_ERROR(2),
		.kAllocationFailed = UVM_CE_ERROR(3),
		.kMalformedEntitlements = UVM_CE_ERROR(4),
		.kQueryCannotBeSatisfied = UVM_CE_ERROR(5),
	},
	.get_legacy_profile_exemptions = get_profile_exemptions,
	.get_udid = get_udid,
	.query_context_to_object = query_context_to_object,
	.TrustCache = {
		.version = TRUST_CACHE_INTERFACE_VERSION,
		.loadModule = tc_load_module,
		.load = tc_load,
		.query = tc_query,
		.getCapabilities = tc_get_capabilities,
		.queryGetTCType = tc_token_type,
		.queryGetCapabilities = tc_token_capabilities,
		.queryGetHashType = tc_token_hash_type,
		.queryGetFlags = tc_token_flags,
		.queryGetConstraintCategory = tc_token_category,
		.constructInvalid = tc_construct_invalid,
		.checkRuntimeForUUID = tc_check_uuid,
		.extractModule = tc_extract_module,
		.getModule = tc_get_module,
		.getUUID = tc_get_uuid,
	},
	.OSEntitlements = {
		.version = OSENTITLEMENTS_INTERFACE_VERSION,
		.adjustContextWithMonitor = ent_adjust_with_monitor,
		.adjustContextWithoutMonitor = ent_adjust_without_monitor,
		.queryEntitlementBoolean = ent_query_boolean,
		.queryEntitlementBooleanWithProc = ent_query_boolean_proc,
		.queryEntitlementString = ent_query_string,
		.queryEntitlementStringWithProc = ent_query_string_proc,
		.copyEntitlementAsOSObject = ent_copy_object,
		.copyEntitlementAsOSObjectWithProc = ent_copy_object_proc,
	},
};

#pragma mark Image4

static void
rt_init(__unused const img4_runtime_t *rt)
{
}

static void *
rt_alloc(__unused const img4_runtime_t *rt, size_t n)
{
	return kalloc_data(n, Z_WAITOK);
}

static void
rt_dealloc(__unused const img4_runtime_t *rt, void *p, size_t n)
{
	kfree_data(p, n);
}

static void
rt_log(__unused const img4_runtime_t *rt, __unused void *handle,
    __unused img4_log_level_t level, __unused const char *fmt, ...)
{
}

static void *
rt_log_handle(__unused const img4_runtime_t *rt)
{
	return NULL;
}

static errno_t
rt_identifier_bool(__unused const img4_runtime_t *rt, __unused const img4_chip_t *chip,
    __unused img4_identifier_t identifier, __unused bool *value)
{
	return ENOTSUP;
}

static errno_t
rt_identifier_uint32(__unused const img4_runtime_t *rt, __unused const img4_chip_t *chip,
    __unused img4_identifier_t identifier, __unused uint32_t *value)
{
	return ENOTSUP;
}

static errno_t
rt_identifier_uint64(__unused const img4_runtime_t *rt, __unused const img4_chip_t *chip,
    __unused img4_identifier_t identifier, __unused uint64_t *value)
{
	return ENOTSUP;
}

static errno_t
rt_identifier_digest(__unused const img4_runtime_t *rt, __unused const img4_chip_t *chip,
    __unused img4_identifier_t identifier, __unused img4_dgst_t *value)
{
	return ENOTSUP;
}

static errno_t
rt_identifier_cstr(__unused const img4_runtime_t *rt, __unused const img4_chip_t *chip,
    __unused img4_identifier_t identifier, __unused img4_cstr_t *value)
{
	return ENOTSUP;
}

static errno_t
rt_execute_object(__unused const img4_runtime_t *rt,
    __unused const img4_runtime_object_spec_t *spec, __unused const img4_buff_t *payload,
    __unused const img4_buff_t *manifest)
{
	return ENOTSUP;
}

static errno_t
rt_copy_object(__unused const img4_runtime_t *rt,
    __unused const img4_runtime_object_spec_t *spec, __unused img4_buff_t *payload,
    __unused size_t *length)
{
	return ENOTSUP;
}

static void *
rt_alloc_type(__unused const img4_runtime_t *rt, __unused void *handle)
{
	return NULL;
}

static void
rt_dealloc_type(__unused const img4_runtime_t *rt, __unused void *handle, __unused void *p)
{
}

static void
rt_set_nonce(__unused const img4_runtime_t *rt, __unused img4_nonce_domain_index_t ndi,
    __unused const img4_nonce_t *n)
{
}

static void
rt_roll_nonce(__unused const img4_runtime_t *rt, __unused img4_nonce_domain_index_t ndi)
{
}

static errno_t
rt_copy_nonce(__unused const img4_runtime_t *rt, __unused img4_nonce_domain_index_t ndi,
    __unused img4_nonce_t *n)
{
	return ENOTSUP;
}

static const img4_runtime_t uvm_img4_runtime = {
	.i4rt_version = IMG4_RUNTIME_STRUCT_VERSION,
	.i4rt_name = "uvm",
	.i4rt_init = rt_init,
	.i4rt_alloc = rt_alloc,
	.i4rt_dealloc = rt_dealloc,
	.i4rt_log = rt_log,
	.i4rt_log_handle = rt_log_handle,
	.i4rt_get_identifier_bool = rt_identifier_bool,
	.i4rt_get_identifier_uint32 = rt_identifier_uint32,
	.i4rt_get_identifier_uint64 = rt_identifier_uint64,
	.i4rt_get_identifier_digest = rt_identifier_digest,
	.i4rt_get_identifier_cstr = rt_identifier_cstr,
	.i4rt_execute_object = rt_execute_object,
	.i4rt_copy_object = rt_copy_object,
	.i4rt_alloc_type = rt_alloc_type,
	.i4rt_dealloc_type = rt_dealloc_type,
	.i4rt_set_nonce = rt_set_nonce,
	.i4rt_roll_nonce = rt_roll_nonce,
	.i4rt_copy_nonce = rt_copy_nonce,
};

static errno_t
i4_copy_nonce(__unused const img4_nonce_domain_t *nd, __unused img4_nonce_t *n)
{
	return ENOTSUP;
}

static errno_t
i4_roll_nonce(__unused const img4_nonce_domain_t *nd)
{
	return ENOTSUP;
}

static const img4_chip_t *
i4_select_chip(void)
{
	return NULL;
}

static img4_firmware_t
i4_firmware_new_from_vnode(__unused const img4_runtime_t *rt,
    __unused const img4_firmware_execution_context_t *exec, __unused img4_4cc_t fourcc,
    __unused vnode_t vn, __unused img4_firmware_flags_t flags)
{
	return NULL;
}

static void
i4_attach_manifest(__unused img4_firmware_t fw, __unused img4_buff_t *buff)
{
}

static errno_t
i4_evaluate(__unused img4_firmware_t fw, __unused const img4_chip_t *chip,
    __unused const img4_nonce_t *nonce)
{
	return ENOTSUP;
}

static void
i4_destroy(img4_firmware_t *fw)
{
	*fw = NULL;
}

static void
i4_buff_dealloc(__unused img4_buff_t *buff)
{
}

static const img4_runtime_object_spec_t *
i4_find_object_spec(__unused img4_4cc_t fourcc)
{
	return NULL;
}

static const img4_buff_t *
i4_get_part(__unused const void *buff, __unused size_t len, __unused img4_buff_t *storage)
{
	return NULL;
}

static const img4_nonce_domain_t *
i4_domain_from_handle(__unused uint32_t handle)
{
	return NULL;
}

static const img4_interface_t uvm_img4 = {
	.i4if_version = IMG4_INTERFACE_VERSION,
	.i4if_v1 = {
		.nonce_domain_copy_nonce = i4_copy_nonce,
		.nonce_domain_roll_nonce = i4_roll_nonce,
	},
	.i4if_v7 = {
		.chip_select_personalized_ap = i4_select_chip,
		.chip_select_effective_ap = i4_select_chip,
		.firmware_new_from_vnode_4xnu = i4_firmware_new_from_vnode,
		.firmware_attach_manifest = i4_attach_manifest,
		.firmware_destroy = i4_destroy,
		.runtime_default = &uvm_img4_runtime,
		.runtime_pmap_cs = &uvm_img4_runtime,
		.buff_dealloc = i4_buff_dealloc,
	},
	.i4if_v9 = {
		.firmware_evaluate = i4_evaluate,
	},
	.i4if_v11 = {
		.runtime_find_object_spec = i4_find_object_spec,
		.runtime_execute_object = rt_execute_object,
		.runtime_copy_object = rt_copy_object,
	},
	.i4if_v12 = {
		.chip_select_categorized_ap = i4_select_chip,
	},
	.i4if_v14 = {
		.nonce_domain_preroll_nonce = i4_copy_nonce,
	},
	.i4if_v15 = {
		.get_manifest = i4_get_part,
		.get_payload = i4_get_part,
	},
	.i4if_v16 = {
		.chip_select_personalized_sep = i4_select_chip,
	},
	.i4if_v17 = {
		.chip_select_cryptex1_boot = i4_select_chip,
		.chip_select_cryptex1_preboot = i4_select_chip,
	},
#if IMG4_INTERFACE_VERSION >= 19
	.i4if_v19 = {
		.nonce_domain_peek_nonce = i4_copy_nonce,
	},
	.i4if_v20 = {
		.nonce_domain_get_from_handle = i4_domain_from_handle,
	},
#endif
};

#pragma mark CoreTrust

static int
ct_evaluate_cms(__unused const uint8_t *cms, __unused size_t cms_len,
    __unused const uint8_t *detached, __unused size_t detached_len,
    __unused bool allow_test, __unused const uint8_t **leaf, __unused size_t *leaf_len,
    __unused CoreTrustPolicyFlags *policy, __unused CoreTrustDigestType *cms_type,
    __unused CoreTrustDigestType *agility_type, __unused const uint8_t **digest,
    __unused size_t *digest_len)
{
	return ENOTSUP;
}

static int
ct_evaluate_cms_key(__unused const uint8_t *cms, __unused size_t cms_len,
    __unused const uint8_t *detached, __unused size_t detached_len,
    __unused const uint8_t *key, __unused size_t key_len,
    __unused CoreTrustDigestType *cms_type, __unused CoreTrustDigestType *agility_type,
    __unused const uint8_t **digest, __unused size_t *digest_len)
{
	return ENOTSUP;
}

static int
ct_evaluate_profile(__unused const uint8_t *profile, __unused size_t profile_len,
    __unused bool allow_test, __unused const uint8_t **content, __unused size_t *content_len)
{
	return ENOTSUP;
}

static int
ct_parse_key(__unused const uint8_t *cert, __unused size_t cert_len,
    __unused const uint8_t **key, __unused size_t *key_len)
{
	return ENOTSUP;
}

static int
ct_parse_cms(__unused const uint8_t *cms, __unused size_t cms_len,
    __unused CoreTrustDigestType max_type, __unused const uint8_t **leaf,
    __unused size_t *leaf_len, __unused const uint8_t **content,
    __unused size_t *content_len, __unused CoreTrustDigestType *cms_type,
    __unused CoreTrustPolicyFlags *policy)
{
	return ENOTSUP;
}

static int
ct_verify_cms(__unused const uint8_t *cms, __unused size_t cms_len,
    __unused const uint8_t *digest, __unused size_t digest_len,
    __unused CoreTrustDigestType max_type, __unused CoreTrustDigestType *agility_type,
    __unused const uint8_t **agility_digest, __unused size_t *agility_len)
{
	return ENOTSUP;
}

static int
ct_verify_chain(__unused const uint8_t *cms, __unused size_t cms_len,
    __unused bool allow_test, __unused CoreTrustDigestType max_type,
    __unused CoreTrustPolicyFlags *policy)
{
	return ENOTSUP;
}

static const coretrust_t uvm_coretrust = {
	.CTEvaluateAMFICodeSignatureCMS = ct_evaluate_cms,
	.CTEvaluateAMFICodeSignatureCMSPubKey = ct_evaluate_cms_key,
	.CTEvaluateProvisioningProfile = ct_evaluate_profile,
	.CTParseKey = ct_parse_key,
	.CTParseAmfiCMS = ct_parse_cms,
	.CTVerifyAmfiCMS = ct_verify_cms,
	.CTVerifyAmfiCertificateChain = ct_verify_chain,
};

void
uvm_trust_register(void)
{
	amfi_interface_register(&uvm_amfi);
	img4_interface_register(&uvm_img4);
	coretrust_interface_register(&uvm_coretrust);
}

STARTUP(SYSCTL, STARTUP_RANK_LATE_NTH(3), uvm_trust_register);
