# Self-pay recovery controls on iOS

Open **Settings → Recovery controls** for the selected quantum wallet. Controls use the current RESCUE authority of an active account. The receiver checks the wallet, network namespace, authority hash, epoch, role nonce, deadline and version-specific signature domain. An undeployed or frozen account cannot open an active control review.

| Action | Effect | Eligibility |
|---|---|---|
| Require RESCUE for payments | Keeps the current keys and changes policy to REQUIRED. | The current RESCUE signer must be available. |
| Permanently lock PRIMARY | Sets the contract's local retirement bit. RESCUE remains the spending role. | A later migration cannot clear the bit. |
| Restore PRIMARY with current keys | Migrates the same authority keys to READY. | The suite must remain eligible, both successor keys must be locally protected and PRIMARY must be unlocked. |
| Recover with original wallet keys | Proposes the immutable birth keys as the successor with the selected READY or REQUIRED policy. The wallet address stays the same. | The current RESCUE signer and both successor keys must pass custody verification. An arbitrary replacement key or a different suite is unsupported. |

The review identifies the current authority, proposed change, request hash and expiry. Authentication authorizes local signing and control-specific estimation. A separate confirmation submits the reviewed signed control at the displayed estimated fee. Leaving the screen or backgrounding the app clears the interactive approval. A saved signed request requires fresh estimation and another confirmation. A submission response leaves the result pending until the outcome reader verifies inclusion and the expected state.

A recovery phrase or encrypted backup alone cannot replace an unavailable current RESCUE key. The UI offers the original or current protected keys. Enrolling an unrelated successor key pair requires a separate custody and backup workflow.
