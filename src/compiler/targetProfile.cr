// === targetProfile.cr ===
// Identity helpers for the driver-provided TargetProfile. Target identity is
// separate from the SourceClosure identity: HDFG caches key on the source
// closure, while mapping caches must key on both the source closure and the
// target capabilities/ABI/authorization.

fn targetProfileText(profile: TargetProfile) -> string:
    text: string, mut = "TP1|"
    text = text + intStr(profile.version) + "|"
    text = appendIdentityText(text, profile.name)
    text = text + intStr(profile.pointerBits) + "|"
    text = identityTextList(text, profile.capabilities)
    text = identityTextList(text, profile.abi)
    text = identityTextList(text, profile.authorization)
    text = identityTextList(text, profile.executionDomains)
    return text

fn targetProfileKey(profile: TargetProfile) -> string:
    return contentDigest(targetProfileText(profile))

// A mapping result is valid only for the same source closure identity and the
// same target profile. Neither component is a semantic authority; they validate
// cached derived results.
fn mappingCacheKey(sourceIdentity: SourceClosureIdentity, target: TargetProfile) -> string:
    return contentDigest(sourceClosureIdentityKey(sourceIdentity) + "|" + targetProfileKey(target))
