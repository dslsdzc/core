// === os/osCommunication.cr ===
// Communication contract types.
//
// Communication exchanges information between independent subjects. Endpoints,
// connections, messages and byte streams are the abstract objects; a concrete
// transport such as local IPC or a network protocol is selected by the platform
// adapter below this contract. Network families are platform extensions and are
// not part of the base local family declared here.
//
// Byte-stream endpoints allow partial transfers and report end-of-stream on a
// normal close. Message endpoints preserve message boundaries: sending is
// atomic, receiving one message never returns a prefix of another, and an
// oversized received message is reported as `MessageTooLarge` and discarded.
// Empty messages are rejected as `InvalidMessage`, because the underlying local
// record transport cannot distinguish an empty message from a peer close.

enum CommunicationFamily:
    | Local

enum CommunicationMode:
    | ByteStream
    | Message

type CommunicationBudget = <
    communicationSendBufferBytes: int
    communicationReceiveBufferBytes: int
>

// A zero budget asks the platform for its default socket buffers.
fn defaultCommunicationBudget() -> CommunicationBudget:
    return <communicationSendBufferBytes: 0, communicationReceiveBufferBytes: 0>

type CommunicationEndpointOptions = <
    communicationFamily: CommunicationFamily
    communicationMode: CommunicationMode
    communicationNonBlocking: bool
    communicationBudget: CommunicationBudget
>

fn defaultCommunicationEndpointOptions() -> CommunicationEndpointOptions:
    return <
        communicationFamily: CommunicationFamily::Local
        communicationMode: CommunicationMode::ByteStream
        communicationNonBlocking: false
        communicationBudget: defaultCommunicationBudget()
    >

// An endpoint address. The family is explicit so a platform can reject an
// address from a different family before touching the transport.
type CommunicationAddress = <
    communicationAddressFamily: CommunicationFamily
    communicationAddressText: string
>

// An open endpoint. The fields are contract-private: callers obtain the handle
// from createEndpoint or acceptEndpoint and pass it back to the operations.
// `communicationBoundAddress` is only used by the platform to release a bound
// local name on close; it is not part of the caller-visible identity.
type EndpointHandle = <
    communicationIdentifier: int
    communicationAddressFamily: CommunicationFamily
    communicationMode: CommunicationMode
    communicationNonBlocking: bool
    communicationBoundAddress: string
    communicationListening: bool
    communicationConnected: bool
>

enum BindResult:
    | Bound

enum ListenResult:
    | Listening

enum ConnectResult:
    | Connected
    | WouldBlock
    | Pending

enum AcceptResult:
    | Accepted(<endpoint: EndpointHandle>)
    | WouldBlock
    | Pending

enum SendBytesResult:
    | Sent(<count: int>)
    | Partial(<count: int>)
    | WouldBlock
    | Pending

enum SendMessageResult:
    | Sent
    | WouldBlock
    | Pending

enum ReceiveBytesResult:
    | Data(<bytes: string>)
    | EndOfStream
    | WouldBlock
    | Pending

enum ReceiveMessageResult:
    | Message(<bytes: string>)
    | PeerClosed
    | WouldBlock
    | Pending

enum CommunicationShutdownMode:
    | Read
    | Write
    | Both

enum CommunicationShutdownResult:
    | Shutdown
