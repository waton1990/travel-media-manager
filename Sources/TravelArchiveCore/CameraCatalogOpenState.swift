/// Coordinates public ImageCaptureCore callbacks while a single catalog request
/// remains bounded by its caller's original deadline. It never manages a clock.
public struct CameraCatalogOpenState: Sendable {
    public enum Action: Equatable, Sendable { case none, requestOpen, ready }
    public enum Acknowledgement: Equatable, Sendable { case opened, passcodeLocked }

    public private(set) var isActive = false
    public private(set) var isOpenPending = false
    public private(set) var hasRetried = false
    private var openAcknowledged = false
    private var openFailedPasscodeLocked = false
    private var completeCatalogReceived = false
    private var waitingForAccess = false
    private var accessRemovalReceived = false

    public init() {}

    public mutating func begin() -> Action {
        self = Self()
        isActive = true
        isOpenPending = true
        return .requestOpen
    }

    public mutating func retire() {
        isActive = false
        isOpenPending = false
    }

    /// An error notification does not acknowledge the outstanding open request.
    /// The matching didOpen callback must arrive before a retry is possible.
    public mutating func receivedPasscodeLocked() {
        guard isActive else { return }
        waitingForAccess = true
    }

    public mutating func receivedAccessRestriction() {
        guard isActive else { return }
        waitingForAccess = true
        accessRemovalReceived = false
    }

    public mutating func receivedAccessRemoval(hasOpenSession: Bool, accessRestricted: Bool) -> Action {
        guard isActive else { return .none }
        accessRemovalReceived = true
        if openAcknowledged && hasOpenSession && !accessRestricted { waitingForAccess = false }
        return advance(hasOpenSession: hasOpenSession, accessRestricted: accessRestricted)
    }

    public mutating func receivedOpenAcknowledgement(_ result: Acknowledgement,
                                                     hasOpenSession: Bool, accessRestricted: Bool) -> Action {
        // A duplicate error callback must neither launch a third attempt nor
        // hide a later successful ACK for the one allowed recovery attempt.
        let recoveringSuccess = result == .opened && hasRetried && hasOpenSession && !openAcknowledged
        guard isActive, isOpenPending || recoveringSuccess else { return .none }
        isOpenPending = false
        switch result {
        case .opened:
            openAcknowledged = true
            openFailedPasscodeLocked = false
            waitingForAccess = accessRestricted
        case .passcodeLocked:
            openAcknowledged = false
            openFailedPasscodeLocked = true
            waitingForAccess = true
        }
        return advance(hasOpenSession: hasOpenSession, accessRestricted: accessRestricted)
    }

    public mutating func receivedCompleteCatalog(hasOpenSession: Bool, accessRestricted: Bool) -> Action {
        guard isActive else { return .none }
        completeCatalogReceived = true
        return advance(hasOpenSession: hasOpenSession, accessRestricted: accessRestricted)
    }

    private mutating func advance(hasOpenSession: Bool, accessRestricted: Bool) -> Action {
        if openAcknowledged && completeCatalogReceived && hasOpenSession && !accessRestricted && !waitingForAccess {
            retire()
            return .ready
        }
        // Exactly one recovery attempt per catalog phase. Repeated unlock/error
        // callbacks cannot form a retry loop or extend the caller's deadline.
        if openFailedPasscodeLocked && waitingForAccess && accessRemovalReceived && !isOpenPending && !hasOpenSession &&
            !accessRestricted && !hasRetried {
            hasRetried = true
            isOpenPending = true
            openAcknowledged = false
            openFailedPasscodeLocked = false
            completeCatalogReceived = false
            return .requestOpen
        }
        return .none
    }
}
