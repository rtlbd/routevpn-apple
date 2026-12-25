// SPDX-License-Identifier: MIT

import SwiftUI

/// The sign-in screens. `AuthFlow` decides which one shows; what the user types lives only here and
/// goes away with the screen.
struct AuthView: View {
    @ObservedObject var flow: AuthFlow
    let pages: Pages

    var body: some View {
        GeometryReader { space in
            ScrollView {
                Group {
                    switch flow.screen {
                    case .identify(let prefill):
                        IdentifyScreen(flow: flow, input: prefill).frame(minHeight: space.size.height)
                    case .password(let email):
                        PasswordScreen(flow: flow, email: email)
                    case .register(let email):
                        RegisterScreen(flow: flow, pages: pages, checkedEmail: email, email: email)
                    case .verifyEmail(let email):
                        CodeScreen(flow: flow, email: email)
                    case .forgot(let email):
                        ForgotScreen(flow: flow, email: email)
                    case .reset(let email):
                        ResetScreen(flow: flow, email: email)
                    }
                }
                .id(flow.screen)
                .padding(.horizontal, 24)
                .column()
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if flow.canGoBack {
                HStack {
                    Button(action: flow.back) {
                        Icon("back", size: 26).frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .foregroundColor(Palette.link)
                    .accessibilityLabel(tr("auth_back"))
                    Spacer()
                }
                .padding(.horizontal, 14)
                .column()
                .background(Palette.background)
            }
        }
    }
}

// MARK: - Parts

private struct Title: View {
    let title: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.title.weight(.bold)).accessibilityAddTraits(.isHeader)
            if let detail = detail { Text(detail).font(.subheadline).foregroundColor(Palette.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
        .padding(.bottom, 22)
    }
}

private struct ErrorText: View {
    let error: AuthError?

    var body: some View {
        if let error = error {
            Text(L10n.text(error)).font(.footnote).foregroundColor(Palette.error)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct NoticeText: View {
    let notice: AuthNotice?

    var body: some View {
        if let notice = notice {
            Text(L10n.text(notice)).font(.subheadline).foregroundColor(Palette.noticeText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Palette.noticeSurface)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.bottom, 16)
        }
    }
}

/// A labelled field with its error below.
private struct Field: View {
    @ObservedObject var flow: AuthFlow
    let field: AuthField
    var label: String?
    let hint: String
    var note: String?
    var secure = false
    var icon: String?
    var content: UITextContentType?
    var keyboard = UIKeyboardType.default
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let label = label {
                Text(label).font(.footnote.weight(.medium)).foregroundColor(Palette.label).accessibilityHidden(true)
            }
            HStack(spacing: 12) {
                if let icon = icon { Icon(icon).foregroundColor(Palette.secondary) }
                input
                    .textContentType(content)
                    .keyboardType(keyboard)
                    .textInputAutocapitalization(field == .name ? .words : .never)
                    .disableAutocorrection(true)
                    .accessibilityLabel(label ?? hint)
                    .frame(minHeight: 52)
            }
            .padding(.horizontal, 16)
            .background(Palette.surface)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(flow.errors[field] == nil ? Palette.fieldBorder : Palette.error)
            )
            if let error = flow.errors[field] {
                ErrorText(error: error)
            } else if let note = note {
                Text(note).font(.footnote).foregroundColor(Palette.secondary)
            }
        }
        .onChange(of: text) { _ in flow.clearError(field) }
    }

    @ViewBuilder private var input: some View {
        let prompt = Text(hint).foregroundColor(Palette.secondary)
        if secure {
            SecureField(hint, text: $text, prompt: prompt)
        } else {
            TextField(hint, text: $text, prompt: prompt)
        }
    }
}

/// "Didn't get it? Resend code", with a countdown until it works again.
private struct ResendRow: View {
    @ObservedObject var flow: AuthFlow

    var body: some View {
        TimelineView(.periodic(from: Date(), by: 1)) { timeline in
            let left = flow.resendSecondsLeft(at: timeline.date)
            HStack(spacing: 8) {
                if left > 0 {
                    let time = String(format: "%d:%02d", locale: L10n.locale, left / 60, left % 60)
                    Text(tr("auth_resend_in", time)).font(.subheadline).monospacedDigit()
                        .foregroundColor(Palette.secondary).frame(minHeight: 44)
                } else {
                    Text(tr("auth_otp_didnt_get")).font(.subheadline).foregroundColor(Palette.secondary)
                    LinkButton(title: tr("auth_resend_code")) { Task { await flow.resendCode() } }.disabled(flow.busy)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Screens

private struct IdentifyScreen: View {
    @ObservedObject var flow: AuthFlow
    @State var input: String

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)
            VStack(spacing: 10) {
                Image("logo").resizable().frame(width: 88, height: 88).accessibilityHidden(true)
                Wordmark(font: .largeTitle)
            }
            .accessibilityElement(children: .combine)
            .padding(.bottom, 40)
            NoticeText(notice: flow.notice)
            VStack(spacing: 12) {
                Field(
                    flow: flow, field: .identifier, hint: tr("auth_identifier_hint"),
                    icon: CardInput.isCard(input) ? "card" : "mail", content: .username, keyboard: .emailAddress,
                    text: Binding(get: { input }, set: { input = CardInput.edited(old: input, new: $0) })
                )
                .submitLabel(.go)
                .onSubmit(submit)
                PrimaryButton(title: tr("auth_log_in"), busy: flow.busy, action: submit)
            }
            Rectangle().fill(Palette.border).frame(height: 1).padding(.top, 28).padding(.bottom, 10)
            PromptLink(prompt: tr("auth_new_here"), title: tr("auth_sign_up"), action: flow.openRegister)
            Spacer(minLength: 24)
            Text(tr("routevpn_version_format", AppInfo.version)).font(.caption).foregroundColor(Palette.secondary)
                .padding(.bottom, 12)
        }
    }

    private func submit() {
        Task { await flow.submit(identifier: input) }
    }
}

private struct PasswordScreen: View {
    @ObservedObject var flow: AuthFlow
    let email: String
    @State private var password = ""

    var body: some View {
        VStack(spacing: 0) {
            Title(title: tr("auth_password_title"), detail: tr("auth_password_subtitle"))
            NoticeText(notice: flow.notice)
            HStack(spacing: 12) {
                Text(Initials.of(name: nil, email: email)).font(.footnote.weight(.bold)).foregroundColor(Palette.onChip)
                    .frame(width: 34, height: 34).background(Palette.chip).clipShape(Circle()).accessibilityHidden(true)
                Text(verbatim: email).font(.subheadline).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                LinkButton(title: tr("auth_change"), action: flow.changeEmail)
            }
            .padding(.leading, 8).padding(.trailing, 14).padding(.vertical, 6)
            .card(radius: 14)
            .padding(.bottom, 24)
            Field(
                flow: flow, field: .password, label: tr("auth_password_label"), hint: tr("auth_password_hint"),
                secure: true, content: .password, text: $password
            )
            .submitLabel(.go)
            .onSubmit(submit)
            HStack {
                Spacer()
                LinkButton(title: tr("auth_forgot_password"), action: flow.openForgot)
            }
            .padding(.bottom, 12)
            VStack(spacing: 12) {
                ErrorText(error: flow.errors[.general])
                PrimaryButton(title: tr("auth_log_in"), busy: flow.busy, action: submit)
            }
        }
    }

    private func submit() {
        Task { await flow.submit(password: password) }
    }
}

private struct RegisterScreen: View {
    @ObservedObject var flow: AuthFlow
    let pages: Pages
    let checkedEmail: String
    @State private var name = ""
    @State var email: String
    @State private var password = ""
    @State private var confirmation = ""

    var body: some View {
        VStack(spacing: 14) {
            Title(
                title: tr("auth_register_title"),
                detail: checkedEmail.isEmpty ? tr("auth_register_subtitle_sign_up") : tr("auth_register_subtitle")
            )
            Field(flow: flow, field: .name, label: tr("auth_name_label"), hint: tr("auth_name_hint"), content: .name, text: $name)
            Field(
                flow: flow, field: .email, label: tr("auth_email_label"), hint: "you@example.com",
                content: .username, keyboard: .emailAddress, text: $email
            )
            Field(
                flow: flow, field: .password, label: tr("auth_password_label"), hint: tr("auth_register_password_hint"),
                note: tr("auth_password_rule"), secure: true, content: .newPassword, text: $password
            )
            Field(
                flow: flow, field: .confirm, label: tr("auth_confirm_password_label"), hint: tr("auth_confirm_hint"),
                secure: true, content: .newPassword, text: $confirmation
            )
            ErrorText(error: flow.errors[.general])
            PrimaryButton(title: tr("auth_register_action"), busy: flow.busy) {
                Task { await flow.submitRegistration(name: name, email: email, password: password, confirmation: confirmation) }
            }
            AcceptLine(pages: pages)
            PromptLink(prompt: tr("auth_have_account"), title: tr("auth_log_in"), action: flow.changeEmail)
        }
        .padding(.bottom, 24)
    }
}

/// "By creating an account you accept the Terms and the Privacy Policy." Only what is written.
private struct AcceptLine: View {
    @ObservedObject var pages: Pages
    @State private var opened: PageContent?

    var body: some View {
        let terms = pages.contents[.terms].map { _ in tr("page_terms_short") }
        let privacy = pages.contents[.privacy].map { _ in tr("account_privacy") }
        Group {
            if let line = line(terms: terms, privacy: privacy) {
                Text(line).font(.footnote).foregroundColor(Palette.secondary).multilineTextAlignment(.center)
            } else {
                Color.clear.frame(height: 0)
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            opened = AppPage(rawValue: url.lastPathComponent).flatMap { pages.contents[$0] }
            return .handled
        })
        .task { await pages.load() }
        .sheet(item: $opened) { content in
            NavigationView { PageView(content: content, closes: true) }
                .navigationViewStyle(.stack).preferredColorScheme(.dark)
        }
    }

    private func line(terms: String?, privacy: String?) -> AttributedString? {
        var line: AttributedString
        if let terms = terms, let privacy = privacy {
            line = AttributedString(tr("page_accept_both", terms, privacy))
        } else if let only = terms ?? privacy {
            line = AttributedString(tr("page_accept_one", only))
        } else {
            return nil
        }
        for (name, page) in [(terms, AppPage.terms), (privacy, AppPage.privacy)] {
            if let name = name, let range = line.range(of: name) {
                line[range].link = URL(string: "page:/" + page.rawValue)
                line[range].foregroundColor = Palette.link
            }
        }
        return line
    }
}

private struct CodeScreen: View {
    @ObservedObject var flow: AuthFlow
    let email: String
    @State private var code = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Icon("mail", size: 28).foregroundColor(Palette.link)
                .frame(width: 56, height: 56).background(Palette.chip)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.top, 12)
            Title(title: tr("auth_otp_title"), detail: tr("auth_otp_message", email))
            NoticeText(notice: flow.notice)
            CodeField(flow: flow, code: $code)
            ResendRow(flow: flow)
            Text(tr("auth_otp_expiry_note")).font(.footnote).foregroundColor(Palette.secondary).padding(.bottom, 24)
            VStack(spacing: 12) {
                ErrorText(error: flow.errors[.general])
                PrimaryButton(title: tr("auth_verify"), busy: flow.busy) { Task { await flow.submit(code: code) } }
            }
            PromptLink(prompt: tr("auth_wrong_email"), title: tr("auth_change_it"), action: flow.changeEmail)
                .padding(.top, 10)
        }
    }
}

/// Six boxes over one real text field, so that the code from the mail can be pasted or filled in.
private struct CodeField: View {
    @ObservedObject var flow: AuthFlow
    @Binding var code: String
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                HStack(spacing: 8) {
                    ForEach(0..<AuthValidator.codeLength, id: \.self) { index in
                        Text(digit(at: index)).font(.title2.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 58)
                            .background(Palette.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(border(at: index), lineWidth: focused && index == code.count ? 2 : 1)
                            )
                    }
                }
                .accessibilityHidden(true)
                TextField("", text: Binding(get: { code }, set: { code = Self.cleaned($0) }))
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .focused($focused)
                    .foregroundColor(.clear)
                    .tint(.clear)
                    .frame(minHeight: 58)
                    .accessibilityLabel(tr("auth_otp_code_description"))
            }
            ErrorText(error: flow.errors[.code])
        }
        .onAppear { focused = true }
        .onChange(of: code) { _ in flow.clearError(.code) }
    }

    private func digit(at index: Int) -> String {
        index < code.count ? String(code[code.index(code.startIndex, offsetBy: index)]) : ""
    }

    private func border(at index: Int) -> Color {
        if flow.errors[.code] != nil { return Palette.error }
        return focused && index == code.count ? Palette.accent : Palette.fieldBorder
    }

    private static func cleaned(_ text: String) -> String {
        String(text.filter(\.isASCIIDigit).prefix(AuthValidator.codeLength))
    }
}

private struct ForgotScreen: View {
    @ObservedObject var flow: AuthFlow
    @State var email: String

    var body: some View {
        VStack(spacing: 14) {
            Title(title: tr("auth_forgot_title"), detail: tr("auth_forgot_subtitle"))
            Field(
                flow: flow, field: .email, label: tr("auth_email_label"), hint: "you@example.com",
                content: .username, keyboard: .emailAddress, text: $email
            )
            ErrorText(error: flow.errors[.general])
            PrimaryButton(title: tr("auth_send_code"), busy: flow.busy) { Task { await flow.submitForgot(email: email) } }
            PromptLink(prompt: tr("auth_remembered"), title: tr("auth_log_in"), action: flow.back)
        }
    }
}

private struct ResetScreen: View {
    @ObservedObject var flow: AuthFlow
    let email: String
    @State private var code = ""
    @State private var password = ""
    @State private var confirmation = ""

    var body: some View {
        VStack(spacing: 14) {
            Title(title: tr("auth_reset_title"), detail: tr("auth_reset_message", email))
            NoticeText(notice: flow.notice)
            Field(
                flow: flow, field: .code, label: tr("auth_code_label"), hint: tr("auth_otp_code_description"),
                content: .oneTimeCode, keyboard: .numberPad, text: $code
            )
            ResendRow(flow: flow)
            Field(
                flow: flow, field: .password, label: tr("auth_new_password_label"), hint: tr("auth_register_password_hint"),
                note: tr("auth_password_rule"), secure: true, content: .newPassword, text: $password
            )
            Field(
                flow: flow, field: .confirm, label: tr("auth_confirm_new_password_label"), hint: tr("auth_confirm_hint"),
                secure: true, content: .newPassword, text: $confirmation
            )
            Text(tr("auth_reset_note")).font(.footnote).foregroundColor(Palette.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            ErrorText(error: flow.errors[.general])
            PrimaryButton(title: tr("auth_save_password"), busy: flow.busy) {
                Task { await flow.submitReset(code: code, password: password, confirmation: confirmation) }
            }
        }
        .padding(.bottom, 24)
    }
}
