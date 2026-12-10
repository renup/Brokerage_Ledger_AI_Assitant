import Foundation
import LocalAuthentication

// Proves that the person holding the phone is the customer, before something important happens.
// A protocol so the view model can be tested with a fake that says yes or no.
protocol Confirmer {
    // True only if the customer passed the check. False for a cancel, a failure, or a phone with no passcode set.
    func confirmCustomerIsPresent(reason: String) async -> Bool
}

// The real check: Face ID, falling back to the phone passcode when Face ID is unavailable or fails
struct LocalAuthenticationConfirmer: Confirmer {
    func confirmCustomerIsPresent(reason: String) async -> Bool {
        let context = LAContext()
        var unavailableReason: NSError?
        // .deviceOwnerAuthentication = biometrics OR passcode. Not possible at all (no passcode set) means no.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &unavailableReason) else { return false }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            // The customer cancelled, or the check failed: either way, do not approve
            return false
        }
    }
}
