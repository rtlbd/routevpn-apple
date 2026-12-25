// SPDX-License-Identifier: MIT

import Foundation

/// Log out and account deletion, in the order that keeps the phone clean: the tunnel goes down
/// first, then the server session ends, then the VPN profile and the local choices are removed.
/// Not used when the server ended the session by itself: then only the login screen opens and a
/// running VPN keeps running.
@MainActor
struct SignOut {
    let stopTunnel: () async -> Void
    let endSession: () async -> Void
    let deleteOnServer: (String) async throws -> Void
    /// Removes the VPN profile and its stored configuration, which holds the private key.
    let removeTunnel: () async -> Void
    let clearChoices: () -> Void

    func signOut() async {
        await stopTunnel()
        await endSession()
        await cleanUp()
    }

    /// The server goes first, while the tunnel may still be up: with the kill switch the API is
    /// reachable only through it. If the server refuses, nothing on the phone changes.
    func deleteAccount(confirmation: String) async throws {
        guard confirmation.nonBlank != nil else { throw APIError.local(ErrorCode.validationFailed) }
        try await deleteOnServer(confirmation)
        await stopTunnel()
        await cleanUp()
    }

    private func cleanUp() async {
        await removeTunnel()
        clearChoices()
    }
}
