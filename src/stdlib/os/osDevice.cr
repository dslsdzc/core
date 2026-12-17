// === os/osDevice.cr ===
// Device contract types.
//
// A device is a resource with device-specific operations. Discovery reports
// identities and locations; the physical location is not the identity. The
// generic layer forwards operations to the platform adapter, where actual
// device-driver and IOCTL knowledge lives.

import @os osStorage
import @os osResult

enum DeviceKind:
    | Character
    | Block

type DeviceIdentity = <
    deviceName: string
>

type DeviceLocation = <
    devicePath: string
>

type Device = <
    identity: DeviceIdentity
    location: DeviceLocation
    kind: DeviceKind
>

type DeviceSet = <
    devices: [Device]
>

// An opened device reference. The handle is opaque; callers obtain it from
// open and return it to the operation functions.
type DeviceHandle = <
    identifier: int
    access: FileAccess
    kind: DeviceKind
>

type DeviceCapabilitySet = <
    canRead: bool
    canWrite: bool
    canControl: bool
    canReset: bool
    canFlush: bool
>

// Device read/write report the completed byte count; the read data is written
// into the caller-provided buffer.
enum DeviceTransferResult:
    | Transferred(<count: int>)
    | Partial(<count: int>)
    | WouldBlock
    | Pending(<token: OperationToken>)

enum DeviceControlResult:
    | Completed(<output: string>)
    | BufferTooSmall(<required: int?>)
    | Partial(<count: int>)
    | Pending(<token: OperationToken>)

enum DeviceResetResult:
    | ResetCompleted
