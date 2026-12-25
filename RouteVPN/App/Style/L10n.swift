// SPDX-License-Identifier: MIT

import Foundation

/// Text from Localizable.strings.
func tr(_ key: String, _ arguments: CVarArg...) -> String {
    let text = NSLocalizedString(key, comment: "")
    return arguments.isEmpty ? text : String(format: text, locale: L10n.locale, arguments: arguments)
}

enum L10n {
    static let isBengali = Bundle.main.preferredLocalizations.first == "bn"

    /// The language the app is shown in (dates and digits follow it, not the phone's region), with
    /// Bengali digits in Bengali as on Android.
    static let locale = Locale(identifier: isBengali ? "bn@numbers=beng" : "en")

    /// `key_one` or `key_other`.
    static func plural(_ key: String, _ count: Int) -> String {
        count == 1 ? tr(key + "_one", count) : tr(key + "_other", count)
    }

    static func text(_ error: APIError) -> String {
        ErrorTexts.serverMessage(for: error) ?? tr(ErrorTexts.key(for: error))
    }

    static func text(_ error: AuthError) -> String {
        switch error {
        case .invalid(let problem): return tr("auth_error_" + problem.rawValue)
        case .api(let error): return text(error)
        }
    }

    static func text(_ notice: AuthNotice) -> String {
        notice == .sessionExpired ? tr("api_error_session_expired") : tr("auth_notice_" + notice.rawValue)
    }

    static func text(_ notice: VPNNotice) -> String {
        switch notice {
        case .api(let error, _): return text(error)
        case .badServerConfig: return tr("api_error_bad_server_config")
        case .tunnelFailed: return tr("ios_tunnel_failed")
        case .subscriptionEnded: return tr("vpn_subscription_ended_disconnected")
        case .usedSavedConfig: return tr("vpn_used_saved_config")
        case .permissionDenied: return tr("vpn_consent_denied")
        }
    }

    static func planName(_ plan: String?) -> String {
        switch PlanName(plan) {
        case .monthly: return tr("account_plan_monthly")
        case .yearly: return tr("account_plan_yearly")
        case .prepaid: return tr("account_plan_prepaid")
        case .other(let text): return text
        case nil: return tr("vpn_plan_unnamed")
        }
    }

    /// "22 Jan 2027", or an empty text without a date.
    static func date(_ iso: String?) -> String {
        VPNFormat.date(iso, locale: locale) ?? ""
    }
}

extension LocalText {
    var text: String { text(bengali: L10n.isBengali) }
}

extension AppPage {
    var title: String {
        switch self {
        case .faq: return tr("account_faq")
        case .privacy: return tr("account_privacy")
        case .terms: return tr("account_terms")
        }
    }
}

extension LocationOption {
    var title: String { isAuto ? "Auto" : name(L10n.locale) }

    var detail: String {
        if isAuto { return tr("routevpn_auto_subtitle") }
        return withCity ? "" : distinctCity.map { _ in cities.joined(separator: ", ") } ?? ""
    }
}
