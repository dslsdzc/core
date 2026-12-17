// === write_error.cr ===
// Errors raised by sidecar writers when the in-memory text does not read back
// as the document it was derived from.

enum ArtifactWriteError:
    | DoesNotReadBack
