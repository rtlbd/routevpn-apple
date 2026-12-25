// SPDX-License-Identifier: MIT

import XCTest
@testable import RouteVPNCore

final class VPNLogicTests: XCTestCase {
    func testRouteConfigAddsOnlyThePhonesKey() {
        let server = "[Interface]\r\nprivatekey = theirs\r\nAddress = 10.0.0.2/32\r\nExcludedApplications = a.b\r\n\r\n[Peer]\r\nPublicKey = p\r\n"
        XCTAssertEqual(
            RouteConfig.build(serverConfig: server, privateKey: "mine="),
            "[Interface]\nPrivateKey = mine=\nAddress = 10.0.0.2/32\n\n[Peer]\nPublicKey = p\n"
        )
    }

    func testStatsAndSpeed() {
        let text = "private_key=00\npublic_key=01\nlast_handshake_time_sec=7\nrx_bytes=1000\ntx_bytes=10\n"
        let first = TunnelStats.parse(text)
        XCTAssertEqual(first, TunnelStats(received: 1000, sent: 10, lastHandshake: 7))
        var meter = TrafficMeter()
        XCTAssertEqual(meter.sample(first, at: 1).downloadPerSecond, 0)
        XCTAssertEqual(
            meter.sample(TunnelStats(received: 5000, sent: 30), at: 3),
            Traffic(downloaded: 5000, uploaded: 30, downloadPerSecond: 2000, uploadPerSecond: 10)
        )
        XCTAssertEqual(meter.sample(TunnelStats(received: 5, sent: 0), at: 4).downloadPerSecond, 0, "restarted")
    }

    private let options = LocationOption.options([
        Region(code: "us-east", countryCode: "US", cities: ["New York"], load: "low"),
        Region(code: "SG", countryCode: "sg", cities: ["Singapore"]),
        Region(code: "us-west", countryCode: "US", cities: ["Los Angeles"], load: "odd"),
        Region(code: "sg", countryCode: "SG"),
        Region(code: "not a code", countryCode: "XX")
    ])
    private let english = Locale(identifier: "en")

    func testLocationNames() {
        XCTAssertEqual(options.map(\.code), ["auto", "us-east", "sg", "us-west"])
        XCTAssertEqual(options[1].name(english), "United States · New York")
        XCTAssertEqual(options[1].load, .low)
        XCTAssertNil(options[3].load)
        XCTAssertEqual(options[2].name(english), "Singapore")
        XCTAssertNil(options[2].distinctCity)
        XCTAssertEqual(LocationOption.unlisted("de").name(english), "Germany")
    }

    private func rows(_ query: String = "", expanded: Set<String> = []) -> [String] {
        LocationList.rows(
            options: options, selected: "sg", recent: ["sg", "us-west"], query: query, expanded: expanded, locale: english
        ).map(\.id)
    }

    func testLocationRows() {
        XCTAssertEqual(rows(), ["auto", "header-recent", "recent-us-west", "header-all", "country-SG", "country-US"])
        XCTAssertEqual(rows(expanded: ["US"]).suffix(2), ["city-us-west", "city-us-east"])
        XCTAssertEqual(rows(" new y"), ["country-US", "city-us-east"])
        XCTAssertEqual(rows("united"), ["country-US", "city-us-west", "city-us-east"])
        XCTAssertEqual(rows("zzz"), ["no-match"])
    }

    func testRecentKeepsTheLastThree() {
        XCTAssertEqual(LocalStore.pushRecent(["a", "b", "c"], "b"), ["b", "a", "c"])
        XCTAssertEqual(LocalStore.pushRecent(["a", "b", "c"], "d"), ["d", "a", "b"])
        XCTAssertEqual(LocalStore.pushRecent(["a"], "auto"), ["a"])
    }

    func testFormats() throws {
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))
        XCTAssertEqual(VPNFormat.date("2027-01-11T00:00:00Z", locale: english, timeZone: utc), "11 Jan 2027")
        XCTAssertEqual(VPNFormat.date("2027-01-11T06:00:00.123456+06:00", locale: english, timeZone: utc), "11 Jan 2027")
        XCTAssertNil(VPNFormat.date("soon", locale: english))
        XCTAssertEqual(VPNFormat.duration(3725, locale: english), "01:02:05")
        let sizes: [(UInt64, String)] = [(0, "0 KB"), (400, "0.4 KB"), (86_000_000, "86 MB"), (999_600, "1 MB"), (120_400_000_000, "120 GB")]
        for (bytes, text) in sizes {
            let size = VPNFormat.dataSize(bytes, locale: english)
            XCTAssertEqual(size.value + " " + size.unit, text)
        }
        let bengali = Locale(identifier: "bn@numbers=beng")
        XCTAssertEqual(VPNFormat.date("2027-01-11T00:00:00Z", locale: bengali, timeZone: utc)?.prefix(3), "১১ ")
        XCTAssertEqual(VPNFormat.duration(3725, locale: bengali), "০১:০২:০৫")
        XCTAssertEqual(VPNFormat.dataSize(400, locale: bengali).value, "০.৪")
        XCTAssertEqual(String(format: "%1$ld / %2$ld", locale: bengali, arguments: [2, 3]), "২ / ৩")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let today = try XCTUnwrap(APIDate.parse("2027-01-08T20:00:00Z"))
        XCTAssertEqual(VPNFormat.daysLeft("2027-01-11T01:00:00Z", from: today, calendar: calendar), 3)
    }

    func testPlanNamesInitialsAndErrorTexts() {
        XCTAssertEqual(PlanName("card-30"), .prepaid)
        XCTAssertEqual(PlanName("team_plus"), .other("Team plus"))
        XCTAssertNil(PlanName(" "))
        XCTAssertEqual(Initials.of(name: "Rahim U. Karim", email: nil), "RK")
        XCTAssertEqual(Initials.of(name: nil, email: "a@b.co"), "A")
        XCTAssertEqual(ErrorTexts.key(for: .local(ErrorCode.regionNotAllowed)), "api_error_country_not_available")
        XCTAssertEqual(ErrorTexts.serverMessage(for: .refused(status: 400, code: "new_code", message: "Hi")), "Hi")
        XCTAssertNil(ErrorTexts.serverMessage(for: .refused(status: 404, code: ErrorCode.notFound, message: "Hi")))
    }

    func testStoredPlanEndsByTheClock() {
        let plan = Subscription(active: true, plan: "monthly", expiresAt: "2027-01-11T00:00:00Z")
        XCTAssertTrue(plan.asOf(Date(timeIntervalSince1970: 0)).active)
        XCTAssertFalse(plan.asOf(Date(timeIntervalSince1970: 4_000_000_000)).active)
    }
}

private final class FakeVPNAccount: VPNAccount {
    var plan: Result<Subscription, APIError> = .success(Subscription(active: true, plan: "monthly"))
    var list: Result<[Region], APIError> = .success([Region(code: "sg", countryCode: "SG")])
    var config: Result<String, APIError> = .success("[Interface]\n")
    var stored: AccountSnapshot?
    var asked: [String] = []
    var delay: UInt64 = 0

    func subscription() async throws -> Subscription { try plan.get() }
    func regions() async throws -> [Region] { try list.get() }

    func vpnConfig(location: String) async throws -> VPNConfig {
        asked.append(location)
        if delay > 0 { try await Task.sleep(nanoseconds: delay) }
        return VPNConfig(server: ServerInfo(regionCode: "sg", countryCode: "SG", city: "Singapore"), text: try config.get())
    }

    func deviceKey() async -> DeviceKeyPair? { DeviceKeyPair(privateKey: "k", publicKey: "p") }
    func snapshot() async -> AccountSnapshot? { stored }
    func remember(server: ServerInfo) async {}
}

@MainActor
private final class FakeTunnel: TunnelControl {
    var status = TunnelStatus.down { didSet { onStatus?(status) } }
    var onStatus: ((TunnelStatus) -> Void)?
    var error: TunnelError?
    var saved = false
    var log: [String] = []

    func refresh() async {}
    func prepare() async throws { if let error = error { throw error } }

    func start(config: String) async throws {
        log.append("start " + config.replacingOccurrences(of: "\n", with: "|"))
        status = .connected
    }

    func startSaved() async throws -> Bool {
        log.append("saved")
        if saved { status = .connected }
        return saved
    }

    func stop() async {
        log.append("stop")
        status = .down
    }
}

@MainActor
final class VPNControllerTests: XCTestCase {
    private let account = FakeVPNAccount()
    private let tunnel = FakeTunnel()

    private func makeController() -> VPNController {
        VPNController(account: account, tunnel: tunnel, local: temporaryStore())
    }

    private func wait(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(nanoseconds: 2_000_000) }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    func testConnectAndDisconnect() async throws {
        let vpn = makeController()
        await vpn.appeared()
        XCTAssertEqual(vpn.state.look, .off)
        XCTAssertEqual(vpn.state.locations.map(\.code), ["auto", "sg"])
        vpn.connect()
        XCTAssertEqual(vpn.state.look, .connecting)
        try await wait { vpn.state.look == .on }
        XCTAssertEqual(tunnel.log, ["start [Interface]|PrivateKey = k|"])
        XCTAssertEqual(vpn.state.autoServer?.code, "sg")
        vpn.disconnect()
        try await wait { vpn.state.look == .off }
        XCTAssertEqual(tunnel.log.last, "stop")
    }

    func testCancelBeforeTheServerAnswersNeverStartsTheTunnel() async throws {
        account.delay = 50_000_000
        let vpn = makeController()
        await vpn.appeared()
        vpn.connect()
        try await wait { !self.account.asked.isEmpty }
        vpn.disconnect()
        try await wait { self.tunnel.log == ["stop"] }
        try await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertEqual(tunnel.log, ["stop"])
        XCTAssertNil(vpn.notice)
        XCTAssertEqual(vpn.state.look, .off)
    }

    func testNewLocationReconnectsOnlyARunningTunnel() async throws {
        let vpn = makeController()
        await vpn.appeared()
        vpn.select(location: "sg")
        XCTAssertEqual(account.asked, [])
        vpn.connect()
        try await wait { vpn.state.look == .on }
        vpn.select(location: "auto")
        try await wait { self.tunnel.log.count == 2 && vpn.state.look == .on }
        XCTAssertEqual(account.asked, ["sg", "auto"])
    }

    func testFailuresGoWhereTheyBelong() async throws {
        let vpn = makeController()
        await vpn.appeared()
        account.config = .failure(.refused(status: 409, code: ErrorCode.deviceLimitReached, message: nil))
        vpn.connect()
        try await wait { vpn.showsDeviceLimit }
        try await wait { !vpn.state.working }

        let none = APIError.refused(status: 503, code: ErrorCode.noServerAvailable, message: nil)
        account.config = .failure(none)
        vpn.select(location: "sg")
        vpn.connect()
        try await wait { vpn.notice != nil }
        XCTAssertEqual(vpn.notice, .api(none, .useAuto))
        try await wait { !vpn.state.working }

        vpn.notice = nil
        account.config = .failure(.refused(status: 402, code: ErrorCode.subscriptionRequired, message: nil))
        vpn.connect()
        try await wait { vpn.state.look == .expired }
        XCTAssertEqual(vpn.state.access, .expired)
        XCTAssertEqual(tunnel.log, [])
    }

    func testOfflineUsesTheSavedServer() async throws {
        let vpn = makeController()
        await vpn.appeared()
        account.config = .failure(.network)
        vpn.connect()
        try await wait { vpn.notice != nil }
        XCTAssertEqual(vpn.notice, .api(.network, .retry))
        try await wait { !vpn.state.working }
        tunnel.saved = true
        vpn.connect()
        try await wait { vpn.notice == .usedSavedConfig }
        XCTAssertEqual(vpn.state.tunnel, .connected)
    }

    func testRefusedPermissionIsExplained() async throws {
        tunnel.error = .permissionDenied
        let vpn = makeController()
        await vpn.appeared()
        vpn.connect()
        try await wait { vpn.notice == .permissionDenied }
        XCTAssertEqual(account.asked, [])
    }

    func testStoredPlanIsShownOfflineAndDoesNotStopAConnect() async {
        account.plan = .failure(.network)
        account.list = .failure(.network)
        account.stored = AccountSnapshot(
            accountId: "u", subscription: Subscription(active: false, plan: "monthly"),
            regions: [Region(code: "de", countryCode: "DE")]
        )
        let vpn = makeController()
        await vpn.appeared()
        XCTAssertNil(vpn.state.loadError)
        XCTAssertEqual(vpn.state.access, .expired)
        XCTAssertEqual(vpn.state.look, .off)
        XCTAssertEqual(vpn.state.locations.map(\.code), ["auto", "de"])
    }

    func testEndedPlanStopsTheRunningTunnel() async {
        tunnel.status = .connected
        account.plan = .success(Subscription(active: false, plan: "monthly"))
        let vpn = makeController()
        await vpn.appeared()
        XCTAssertEqual(tunnel.log, ["stop"])
        XCTAssertEqual(vpn.notice, .subscriptionEnded)
        XCTAssertEqual(vpn.state.look, .expired)
    }

    func testNothingStartsAfterSignOutBegan() async throws {
        account.delay = 30_000_000
        let vpn = makeController()
        await vpn.appeared()
        vpn.connect()
        await vpn.shutDown()
        vpn.connect()
        vpn.select(location: "sg")
        try await Task.sleep(nanoseconds: 60_000_000)
        XCTAssertEqual(tunnel.log, ["stop"])
    }

    func testSignOutOrder() async throws {
        var log: [String] = []
        var refusal: APIError?
        let steps = SignOut(
            stopTunnel: { log.append("stop") }, endSession: { log.append("session") },
            deleteOnServer: { _ in
                if let refusal = refusal { throw refusal }
                log.append("delete")
            },
            removeTunnel: { log.append("remove") }, clearChoices: { log.append("clear") }
        )
        await steps.signOut()
        XCTAssertEqual(log, ["stop", "session", "remove", "clear"])
        log = []
        try await steps.deleteAccount(confirmation: "secret")
        XCTAssertEqual(log, ["delete", "stop", "remove", "clear"])
        log = []
        refusal = .network
        await assertThrows(.network) { try await steps.deleteAccount(confirmation: "secret") }
        XCTAssertEqual(log, [])
    }
}
