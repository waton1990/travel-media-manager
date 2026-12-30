import Testing
@testable import TravelArchiveCore

struct CameraCatalogOpenStateTests {
    @Test func completeCatalogBeforeOpenAcknowledgementDoesNotOpenEarly() {
        var state = CameraCatalogOpenState()
        #expect(state.begin() == .requestOpen)
        #expect(state.receivedCompleteCatalog(hasOpenSession: true, accessRestricted: false) == .none)
        #expect(state.receivedOpenAcknowledgement(.opened, hasOpenSession: true, accessRestricted: false) == .ready)
        #expect(!state.isActive && !state.isOpenPending)
    }

    @Test func successfulOpenStillRequiresFullCatalogAndCurrentAccess() {
        var state = CameraCatalogOpenState()
        _ = state.begin()
        #expect(state.receivedOpenAcknowledgement(.opened, hasOpenSession: true, accessRestricted: true) == .none)
        #expect(state.receivedCompleteCatalog(hasOpenSession: true, accessRestricted: true) == .none)
        #expect(state.receivedAccessRemoval(hasOpenSession: true, accessRestricted: false) == .ready)
        #expect(!state.hasRetried)
    }

    @Test func explicitLockedOpenWaitsForRemovalThenRetriesOnlyOnce() {
        var state = CameraCatalogOpenState()
        _ = state.begin()
        #expect(state.receivedOpenAcknowledgement(.passcodeLocked, hasOpenSession: false, accessRestricted: true) == .none)
        #expect(!state.isOpenPending && state.isActive)
        #expect(state.receivedAccessRemoval(hasOpenSession: false, accessRestricted: false) == .requestOpen)
        #expect(state.hasRetried && state.isOpenPending)
        for _ in 0..<4 {
            #expect(state.receivedAccessRemoval(hasOpenSession: false, accessRestricted: false) == .none)
        }
        #expect(state.receivedOpenAcknowledgement(.opened, hasOpenSession: true, accessRestricted: false) == .none)
        #expect(state.receivedCompleteCatalog(hasOpenSession: true, accessRestricted: false) == .ready)
    }

    @Test func removalBeforeLockedAcknowledgementWaitsForOutstandingRequest() {
        var state = CameraCatalogOpenState()
        _ = state.begin()
        state.receivedPasscodeLocked()
        #expect(state.receivedAccessRemoval(hasOpenSession: false, accessRestricted: false) == .none)
        #expect(state.isOpenPending && !state.hasRetried)
        #expect(state.receivedOpenAcknowledgement(.passcodeLocked, hasOpenSession: false, accessRestricted: false) == .requestOpen)
        #expect(state.hasRetried && state.isOpenPending)
    }

    @Test func errorNotificationDoesNotAcknowledgeOpenOrCauseParallelOpen() {
        var state = CameraCatalogOpenState()
        _ = state.begin()
        for _ in 0..<4 { state.receivedPasscodeLocked() }
        #expect(state.receivedAccessRemoval(hasOpenSession: false, accessRestricted: false) == .none)
        #expect(state.isOpenPending && !state.hasRetried)
        #expect(state.receivedOpenAcknowledgement(.opened, hasOpenSession: true, accessRestricted: false) == .none)
        #expect(state.receivedCompleteCatalog(hasOpenSession: true, accessRestricted: false) == .ready)
    }

    @Test func existingSessionIsNeverReopenedByUnlockNotification() {
        var state = CameraCatalogOpenState()
        _ = state.begin()
        state.receivedPasscodeLocked()
        #expect(state.receivedAccessRemoval(hasOpenSession: true, accessRestricted: false) == .none)
        #expect(state.receivedOpenAcknowledgement(.opened, hasOpenSession: true, accessRestricted: false) == .none)
        #expect(!state.hasRetried)
        #expect(state.receivedCompleteCatalog(hasOpenSession: true, accessRestricted: false) == .ready)
    }

    @Test func successfulSessionLosingAccessCannotRetryWithoutFailedOpenAcknowledgement() {
        var state = CameraCatalogOpenState()
        _ = state.begin()
        _ = state.receivedOpenAcknowledgement(.opened, hasOpenSession: true, accessRestricted: false)
        state.receivedPasscodeLocked()
        #expect(state.receivedAccessRemoval(hasOpenSession: false, accessRestricted: false) == .none)
        #expect(!state.hasRetried && !state.isOpenPending)
    }

    @Test func cancellationOrTimeoutRetiresAllQueuedRecoveryCallbacks() {
        for finishBeforeAcknowledgement in [true, false] {
            var state = CameraCatalogOpenState()
            _ = state.begin()
            state.receivedPasscodeLocked()
            if !finishBeforeAcknowledgement {
                _ = state.receivedOpenAcknowledgement(.passcodeLocked, hasOpenSession: false, accessRestricted: true)
            }
            state.retire()
            #expect(state.receivedAccessRemoval(hasOpenSession: false, accessRestricted: false) == .none)
            #expect(state.receivedOpenAcknowledgement(.opened, hasOpenSession: true, accessRestricted: false) == .none)
            #expect(state.receivedCompleteCatalog(hasOpenSession: true, accessRestricted: false) == .none)
            #expect(!state.isActive && !state.isOpenPending)
        }
    }

    @Test func repeatedErrorsAndUnlocksCannotCreateAnUnboundedRetryLoop() {
        var state = CameraCatalogOpenState()
        _ = state.begin()
        _ = state.receivedOpenAcknowledgement(.passcodeLocked, hasOpenSession: false, accessRestricted: true)
        #expect(state.receivedAccessRemoval(hasOpenSession: false, accessRestricted: false) == .requestOpen)
        for _ in 0..<4 {
            #expect(state.receivedOpenAcknowledgement(.passcodeLocked, hasOpenSession: false, accessRestricted: true) == .none)
            state.receivedAccessRestriction()
            #expect(state.receivedAccessRemoval(hasOpenSession: false, accessRestricted: false) == .none)
        }
        #expect(state.hasRetried && state.isActive)
    }

    @Test func duplicateLockedAcknowledgementDoesNotHideSuccessfulRecovery() {
        var state = CameraCatalogOpenState()
        _ = state.begin()
        _ = state.receivedOpenAcknowledgement(.passcodeLocked, hasOpenSession: false, accessRestricted: true)
        _ = state.receivedAccessRemoval(hasOpenSession: false, accessRestricted: false)
        #expect(state.receivedOpenAcknowledgement(.passcodeLocked, hasOpenSession: false, accessRestricted: false) == .none)
        #expect(state.receivedOpenAcknowledgement(.opened, hasOpenSession: true, accessRestricted: false) == .none)
        #expect(state.receivedCompleteCatalog(hasOpenSession: true, accessRestricted: false) == .ready)
    }

    @Test func originalPresentationReopenRequiresItsOwnCompleteCatalog() {
        var state = CameraCatalogOpenState()
        _ = state.begin()
        _ = state.receivedOpenAcknowledgement(.opened, hasOpenSession: true, accessRestricted: false)
        #expect(state.receivedCompleteCatalog(hasOpenSession: true, accessRestricted: false) == .ready)
        state.retire()
        #expect(state.begin() == .requestOpen)
        #expect(state.receivedOpenAcknowledgement(.opened, hasOpenSession: true, accessRestricted: false) == .none)
        #expect(state.receivedAccessRemoval(hasOpenSession: true, accessRestricted: false) == .none)
        #expect(state.receivedCompleteCatalog(hasOpenSession: true, accessRestricted: false) == .ready)
    }

    @Test func freshRestrictionInvalidatesEarlierRemovalBeforeOpenFailure() {
        var state = CameraCatalogOpenState()
        _ = state.begin()
        _ = state.receivedAccessRemoval(hasOpenSession: false, accessRestricted: false)
        state.receivedAccessRestriction()
        #expect(state.receivedOpenAcknowledgement(.passcodeLocked, hasOpenSession: false, accessRestricted: true) == .none)
        #expect(!state.hasRetried)
        #expect(state.receivedAccessRemoval(hasOpenSession: false, accessRestricted: false) == .requestOpen)
    }

    @Test func readyStateIgnoresRepeatedCallbacksAndCannotReopen() {
        var state = CameraCatalogOpenState()
        _ = state.begin()
        _ = state.receivedOpenAcknowledgement(.opened, hasOpenSession: true, accessRestricted: false)
        _ = state.receivedCompleteCatalog(hasOpenSession: true, accessRestricted: false)
        state.receivedAccessRestriction()
        state.receivedPasscodeLocked()
        #expect(state.receivedAccessRemoval(hasOpenSession: false, accessRestricted: false) == .none)
        #expect(state.receivedOpenAcknowledgement(.passcodeLocked, hasOpenSession: false, accessRestricted: false) == .none)
        #expect(state.receivedCompleteCatalog(hasOpenSession: true, accessRestricted: false) == .none)
    }

    @Test func actualOriginalModeSequenceRecoversAnOpenLockedSessionWithoutAnotherSuccessAck() {
        var state = CameraCatalogOpenState()
        _ = state.begin()
        _ = state.receivedOpenAcknowledgement(.opened, hasOpenSession: true, accessRestricted: false)
        #expect(state.receivedCompleteCatalog(hasOpenSession: true, accessRestricted: false) == .ready)
        state.retire() // Original presentation close is acknowledged before phase 2.
        #expect(state.begin() == .requestOpen)
        #expect(state.receivedOpenAcknowledgement(.passcodeLocked, hasOpenSession: true, accessRestricted: true) == .none)
        #expect(state.receivedAccessRemoval(hasOpenSession: true, accessRestricted: false) == .none)
        #expect(!state.hasRetried && !state.isOpenPending)
        #expect(state.receivedCompleteCatalog(hasOpenSession: true, accessRestricted: false) == .ready)
        #expect(!state.isActive && !state.hasRetried)
        #expect(state.diagnosticState.failedLocked && !state.diagnosticState.acknowledged)
    }

    @Test func lockedRecoveryRequiresTheOpenAcknowledgementNotJustAnErrorNotification() {
        var state = CameraCatalogOpenState()
        _ = state.begin()
        state.receivedPasscodeLocked()
        #expect(state.receivedAccessRemoval(hasOpenSession: true, accessRestricted: false) == .none)
        #expect(state.receivedCompleteCatalog(hasOpenSession: true, accessRestricted: false) == .none)
        #expect(state.isOpenPending && state.isActive)
    }

    @Test func lockedRecoveryRequiresAnExplicitAccessRemoval() {
        var state = CameraCatalogOpenState()
        _ = state.begin()
        _ = state.receivedOpenAcknowledgement(.passcodeLocked, hasOpenSession: true, accessRestricted: true)
        #expect(state.receivedCompleteCatalog(hasOpenSession: true, accessRestricted: false) == .none)
        #expect(state.isActive)
    }

    @Test func lockedRecoveryRequiresFreshCompleteCatalogForThisPhase() {
        var state = CameraCatalogOpenState()
        _ = state.begin()
        _ = state.receivedOpenAcknowledgement(.opened, hasOpenSession: true, accessRestricted: false)
        _ = state.receivedCompleteCatalog(hasOpenSession: true, accessRestricted: false)
        state.retire()
        _ = state.begin()
        _ = state.receivedOpenAcknowledgement(.passcodeLocked, hasOpenSession: true, accessRestricted: true)
        for _ in 0..<4 { #expect(state.receivedAccessRemoval(hasOpenSession: true, accessRestricted: false) == .none) }
        #expect(state.isActive && !state.diagnosticState.complete)
    }

    @Test func lockedRecoveryCannotReadyWhileSessionIsAbsentOrRestricted() {
        var state = CameraCatalogOpenState()
        _ = state.begin()
        _ = state.receivedOpenAcknowledgement(.passcodeLocked, hasOpenSession: true, accessRestricted: true)
        _ = state.receivedAccessRemoval(hasOpenSession: true, accessRestricted: false)
        #expect(state.receivedCompleteCatalog(hasOpenSession: true, accessRestricted: true) == .none)
        #expect(state.receivedCompleteCatalog(hasOpenSession: false, accessRestricted: true) == .none)
        // An absent session may use the existing single retry, but never ready.
        #expect(state.receivedCompleteCatalog(hasOpenSession: false, accessRestricted: false) == .requestOpen)
        #expect(state.isOpenPending && !state.diagnosticState.complete)
        #expect(state.receivedCompleteCatalog(hasOpenSession: true, accessRestricted: false) == .none)
    }

    @Test func renewedRestrictionRevokesPreviousRecoveryEvidence() {
        var state = CameraCatalogOpenState()
        _ = state.begin()
        _ = state.receivedOpenAcknowledgement(.passcodeLocked, hasOpenSession: true, accessRestricted: true)
        _ = state.receivedAccessRemoval(hasOpenSession: true, accessRestricted: false)
        state.receivedAccessRestriction()
        #expect(state.receivedCompleteCatalog(hasOpenSession: true, accessRestricted: false) == .none)
        #expect(state.receivedAccessRemoval(hasOpenSession: true, accessRestricted: false) == .ready)
    }

    @Test func closeCancelOrTimeoutCannotRestoreAnAlreadyRetiredLockedPhase() {
        for retireBeforeRemoval in [true, false] {
            var state = CameraCatalogOpenState()
            _ = state.begin()
            _ = state.receivedOpenAcknowledgement(.passcodeLocked, hasOpenSession: true, accessRestricted: true)
            if !retireBeforeRemoval { _ = state.receivedAccessRemoval(hasOpenSession: true, accessRestricted: false) }
            state.retire()
            #expect(state.receivedAccessRemoval(hasOpenSession: true, accessRestricted: false) == .none)
            #expect(state.receivedCompleteCatalog(hasOpenSession: true, accessRestricted: false) == .none)
            #expect(!state.isActive && !state.isOpenPending)
        }
    }
}
