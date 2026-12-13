#include "tos_quantum.h"
#include "mldsa_native.h"
#include "slh_dsa.h"
#include <string.h>

#ifndef TOS_Quantum_ML_PREFIX
#define TOS_Quantum_ML_PREFIX tos_mobile_mldsa44
#endif
#define JOIN_INNER(a,b) a##b
#define JOIN(a,b) JOIN_INNER(a,b)
#define M(sym) JOIN(TOS_Quantum_ML_PREFIX, _##sym)

/* All three portable instantiations share this ABI. */
#define DECLARE_SUITE(prefix) \
  extern __typeof__(M(keypair_internal)) prefix##_keypair_internal; \
  extern __typeof__(M(signature_internal)) prefix##_signature_internal; \
  extern __typeof__(M(verify)) prefix##_verify

DECLARE_SUITE(tos_mobile_mldsa65);
DECLARE_SUITE(tos_mobile_mldsa87);

struct primary_suite {
  size_t pk_size, sig_size;
  __typeof__(&M(keypair_internal)) keygen;
  __typeof__(&M(signature_internal)) sign;
  __typeof__(&M(verify)) verify;
};

#define PRIMARY_SUITE(n) { MLDSA_PUBLICKEYBYTES(n), MLDSA_BYTES(n), \
  tos_mobile_mldsa##n##_keypair_internal, tos_mobile_mldsa##n##_signature_internal, \
  tos_mobile_mldsa##n##_verify }

static const struct primary_suite *primary(int role) {
  static const struct primary_suite ml44 = PRIMARY_SUITE(44);
  static const struct primary_suite ml65 = PRIMARY_SUITE(65);
  static const struct primary_suite ml87 = PRIMARY_SUITE(87);
  switch (role) {
    case 1: return &ml44;
    case 5: return &ml65;
    case 6: return &ml87;
    default: return NULL;
  }
}

static void wipe(void *data, size_t size) {
  volatile uint8_t *p = (volatile uint8_t *)data;
  while (size--) *p++ = 0;
}
static const char *context(int role, int purpose) {
  if (role == 5) return purpose == 4 ? "TOS-QSP-MLDSA65-v3" : NULL;
  if (role == 6) return purpose == 4 ? "TOS-QSP-MLDSA87-v2" : NULL;
  if (role != 1 && role != 2) return NULL;
  if (purpose == 1) return role == 1 ? "TOS-AUTH-V2-ML-DSA-44-v1" : "TOS-AUTH-SLH-DSA-SHA2-128S-v1";
  if (purpose == 4) return role == 1 ? "TOS-QSP-MLDSA44-v1" : "TOS-QSP-SLH128S-v1";
  if (purpose == 5) return role == 1 ? "TOS-QSP-POP-MLDSA44-v1" : "TOS-QSP-POP-SLH128S-v1";
  if (purpose == 6 && role == 2) return "TOS-QSP-SLH128S-v2";
  if (purpose == 7 && role == 2) return "TOS-QSP-SLH128S-v3";
  if (purpose == 2) return "TOS-RESCUE-POP-v1";
  if (purpose == 3 && role == 2) return "TOS-RESCUE-FEE-PREP-v1";
  return NULL;
}
int tos_quantum_supports_purpose(int role, int purpose) { return context(role, purpose) != NULL; }
size_t tos_quantum_seed_size(int role) { return primary(role) ? 32 : role == 2 ? 48 : 0; }
size_t tos_quantum_public_key_size(int role) { return primary(role) ? primary(role)->pk_size : role == 2 ? 32 : 0; }
size_t tos_quantum_signature_size(int role) { return primary(role) ? primary(role)->sig_size : role == 2 ? 7856 : 0; }
size_t tos_quantum_entropy_size(int role) { return primary(role) ? 32 : role == 2 ? 16 : 0; }
static int keygen(int role, const uint8_t *seed, uint8_t *sk, uint8_t *pk) {
  if (primary(role)) return primary(role)->keygen(pk, sk, seed);
  return slh_keygen_internal(sk, pk, seed, seed + 16, seed + 32, &slh_dsa_sha2_128s);
}
int tos_quantum_public_key(int role, const uint8_t *seed, size_t seed_size, uint8_t *pk, size_t pk_size) {
  uint8_t sk[MLDSA_SECRETKEYBYTES(87)] = {0};
  int rc = -1;
  if (!pk || !pk_size || pk_size != tos_quantum_public_key_size(role)) return -1;
  if (seed && seed_size == tos_quantum_seed_size(role)) rc = keygen(role, seed, sk, pk);
  wipe(sk, sizeof(sk));
  if (rc) wipe(pk, pk_size);
  return rc ? -1 : 0;
}
int tos_quantum_verify(int role, int purpose, const uint8_t *pk, size_t pk_size,
                   const uint8_t *digest, size_t digest_size, const uint8_t *sig, size_t sig_size) {
  const char *ctx = context(role, purpose);
  if (!ctx || !pk || !digest || !sig || digest_size != 32 ||
      pk_size != tos_quantum_public_key_size(role) || sig_size != tos_quantum_signature_size(role)) return 0;
  if (primary(role)) return primary(role)->verify(sig, digest, digest_size, (const uint8_t *)ctx, strlen(ctx), pk) == 0;
  return slh_verify(digest, digest_size, sig, sig_size, (const uint8_t *)ctx, strlen(ctx), pk, &slh_dsa_sha2_128s) == 1;
}
int tos_quantum_sign(int role, int purpose, const uint8_t *seed, size_t seed_size,
                 const uint8_t *entropy, size_t entropy_size, const uint8_t *digest, size_t digest_size,
                 uint8_t *sig, size_t sig_size) {
  uint8_t sk[MLDSA_SECRETKEYBYTES(87)] = {0}, pk[MLDSA_PUBLICKEYBYTES(87)] = {0}, prefix[64] = {0};
  const char *ctx = context(role, purpose);
  int rc = -1;
  if (!sig || !sig_size || sig_size != tos_quantum_signature_size(role)) return -1;
  if (!ctx || !seed || seed_size != tos_quantum_seed_size(role) || !entropy ||
      entropy_size != tos_quantum_entropy_size(role) || !digest || digest_size != 32) goto done;
  if (keygen(role, seed, sk, pk)) goto done;
  if (primary(role)) {
    size_t n = strlen(ctx);
    prefix[0] = 0; prefix[1] = (uint8_t)n; memcpy(prefix + 2, ctx, n);
    rc = primary(role)->sign(sig, digest, digest_size, prefix, n + 2, entropy, sk, 0);
  } else {
    rc = slh_sign(sig, digest, digest_size, (const uint8_t *)ctx, strlen(ctx), sk, entropy,
                  &slh_dsa_sha2_128s) == sig_size ? 0 : -1;
  }
  if (rc || !tos_quantum_verify(role, purpose, pk, tos_quantum_public_key_size(role), digest, digest_size, sig, sig_size)) rc = -1;
done:
  wipe(sk, sizeof(sk)); wipe(pk, sizeof(pk)); wipe(prefix, sizeof(prefix));
  if (rc) wipe(sig, sig_size);
  return rc ? -1 : 0;
}
