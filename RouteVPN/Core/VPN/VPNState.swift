// SPDX-License-Identifier: MIT

import Foundation

/// What the subscription allows.
enum SubscriptionAccess {
    /// Not loaded (yet). Connecting is allowed; the server decides.
    case unknown
    case active
    /// There was a plan and it has ended.
    case expired
    /// The account never had a plan.
    case none

    init(_ subscription: Subscription) {
        if subscription.active {
            self = .active
        } else if subscription.plan?.nonBlank == nil && subscription.expiresAt?.nonBlank == nil {
            self = .none
        } else {
            self = .expired
        }
    }
}

enum TunnelStatus: Equatable {
    case down
    /// Starting, or running and waiting for the server's first answer.
    case connecting
    /// The server answered (handshake seen).
    case connected
    /// Being stopped.
    case stopping
}

/// Look of the connect button and the status texts.
enum VPNLook {
    case off, connecting, on, expired
}

/// Everything the VPN screen draws. Built by `VPNController`.
struct VPNState: Equatable {
    /// First load still running and nothing stored to show.
    var loading = true
    /// The last load failed and there is nothing else to show; offered with Retry.
    var loadError: APIError?
    var access = SubscriptionAccess.unknown
    var subscription: Subscription?
    /// `subscription` comes from the stored copy and the Core has not confirmed it yet. Shown, but
    /// it never stops a connect: the Core decides.
    var subscriptionStored = false
    var locations = [LocationOption.auto]
    /// AUTO or a region code.
    var selected = RegionCode.auto
    var recent: [String] = []
    var tunnel = TunnelStatus.down
    /// A connect is running (fetching the configuration, starting the tunnel).
    var working = false
    /// The server of the last configuration, if known.
    var server: ServerInfo?

    var look: VPNLook {
        if working || tunnel == .connecting { return .connecting }
        if tunnel == .connected { return .on }
        return canConnect ? .off : .expired
    }

    /// False when the Core said the subscription has ended or never existed.
    var canConnect: Bool {
        subscriptionStored || (access != .expired && access != .none)
    }

    var selectedOption: LocationOption {
        locations.first { $0.code == selected } ?? .unlisted(selected)
    }

    /// While connected with AUTO selected: the region it chose, if known.
    var autoServer: LocationOption? {
        guard look == .on, selected == RegionCode.auto, let server = server else { return nil }
        let code = RegionCode.normalize(server.regionCode)
        guard code != RegionCode.auto else { return nil }
        let cities = server.city?.nonBlank.map { [$0] } ?? locations.first { $0.code == code }?.cities ?? []
        return LocationOption(code: code, countryCode: server.countryCode.uppercased(), cities: cities)
    }
}

/// Extra action offered with a message.
enum NoticeAction {
    case none, useAuto, retry
}

/// A message for the user, shown once.
enum VPNNotice: Equatable {
    case api(APIError, NoticeAction)
    /// The server's configuration could not be used.
    case badServerConfig
    /// The system refused to start the tunnel.
    case tunnelFailed
    /// The subscription has ended, so the running tunnel was stopped.
    case subscriptionEnded
    /// The API could not be reached; the last saved server was used instead.
    case usedSavedConfig
    /// The user did not allow the VPN profile.
    case permissionDenied
}

/// What the VPN screen does with a failed API call besides showing its message.
enum ConnectRoute {
    case subscriptionRequired
    /// Open Devices.
    case deviceLimit
    /// No server in the chosen region, or the plan does not include it.
    case tryAuto
    /// The session is over: the login screen opens and the VPN is left alone.
    case sessionEnded
    case retry
    case message

    init(_ error: APIError, selectedIsAuto: Bool) {
        switch error {
        case .network:
            self = .retry
        case .unexpected(let status):
            self = (status ?? 500) >= 500 ? .retry : .message
        case .refused(let status, let code, _):
            switch code {
            case ErrorCode.subscriptionRequired: self = .subscriptionRequired
            case ErrorCode.deviceLimitReached: self = .deviceLimit
            case ErrorCode.noServerAvailable: self = selectedIsAuto ? .retry : .tryAuto
            case ErrorCode.regionNotAllowed: self = selectedIsAuto ? .message : .tryAuto
            case ErrorCode.connectionNotReady, ErrorCode.rateLimited: self = .retry
            // The session manager signs out by itself; the app follows its state.
            case ErrorCode.notSignedIn: self = .sessionEnded
            default: self = status >= 500 ? .retry : .message
            }
        }
    }

    var action: NoticeAction {
        switch self {
        case .tryAuto: return .useAuto
        case .retry: return .retry
        case .subscriptionRequired, .deviceLimit, .sessionEnded, .message: return .none
        }
    }
}
