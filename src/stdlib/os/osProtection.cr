// === os/osProtection.cr ===
// Protection contract types.
//
// Protection is about who may perform which operation on which resource.
// `Denied` is a successful authorization result, not an error. Authority
// handles carry a narrower capability; a subject may present one when it checks
// authority, in which case that capability (not the platform identity) is the
// authority being checked.

enum ProtectionOperation:
    | Read
    | Write
    | Execute
    | Delete
    | ChangeProtection

type ProtectionResource = <
    resourcePath: string
>

// A capability narrowed to a resource and an operation set. The operation set
// is the authoritative scope; the lifetime is caller-managed (0 means no
// expiration has been requested). The identity slots are opaque to the
// contract; a platform adapter decides how they name a subject.
type AuthorityHandle = <
    authorityPrimaryId: int
    authoritySecondaryId: int
    authorityResource: ProtectionResource
    authorityOperations: [ProtectionOperation]
    authorityLifetime: int
    authorityRevoked: bool
>

type ProtectionSubject = <
    subjectPrimaryId: int
    subjectSecondaryId: int
    // Groups beyond the primary group that may grant the group permission bits.
    subjectSupplementaryIds: [int]
    subjectAuthority: AuthorityHandle?
>

enum AuthorityCheckResult:
    | Allowed
    | Denied

enum AuthorityDelegationResult:
    | Delegated(<handle: AuthorityHandle>)

// Revocation is per-handle. Handles are values, so revoking one handle does not
// retroactively revoke copies or previously delegated handles; each delegated
// handle is revoked independently.
enum AuthorityRevocationResult:
    | Revoked
    | AlreadyRevoked

type ProtectionDescriptor = <
    protectionPrimaryId: int
    protectionSecondaryId: int
    protectionAccess: int
>

enum ProtectionUpdateResult:
    | Updated
