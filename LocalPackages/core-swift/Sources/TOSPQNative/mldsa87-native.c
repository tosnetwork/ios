/* Instantiate the pinned portable backend in its own namespace. */
#undef MLD_CONFIG_FILE
#define MLD_CONFIG_FILE "mldsa87-config.h"
#include "vendor/mldsa/mldsa_native.c"
