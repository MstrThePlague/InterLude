//  RemoteTests.swift
//  InterLudeCoreTests
//
//  The web app's routes, commands and settings, its page and files, and recognising Tailscale addresses.

import Testing
import Foundation
@testable import InterLudeCore

@Suite struct RemoteTests {
    let token = "abc123"
    /// The checkout's own web app.
    let files = WebFiles(folders: [URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Web").standardized])
    private func route(_ method: String, _ target: String) -> RemoteRoute? {
        RemoteRoutes.route(HTTPRequest(requestLine: "\(method) \(target) HTTP/1.1")!, token: token)
    }

    @Test func parsesRequestLine() {
        let r = HTTPRequest(requestLine: "POST /remote/x/api/volume?v=0.4&x=a%20b HTTP/1.1")
        #expect(r?.method == "POST")
        #expect(r?.path == "/remote/x/api/volume")
        #expect(r?.query == ["v": "0.4", "x": "a b"])
        #expect(HTTPRequest(requestLine: "DELETE /x HTTP/1.1") == nil)
        #expect(HTTPRequest(requestLine: "GET") == nil)
    }

    @Test func streamHostsMustBeLocal() {
        func local(_ host: String?, _ names: [String] = []) -> Bool {
            HTTPRequest(path: "/stream/live.m3u8", headers: host.map { ["host": $0] } ?? [:]).hostIsLocal(orOneOf: names)
        }
        for host in ["192.168.1.50:8642", "10.0.0.2", "[fe80::1]:8642", "localhost:8642", "ubu-app-server:8642", "Mac.local:8642",
                     "server.lan", "nas.home.arpa", "server.tail896e40.ts.net:8443", "server.ts.net."] {
            #expect(local(host), "\(host)")
        }
        #expect(local(nil))                                             // a speaker that sends no Host
        // A website's own name, however it is dressed up.
        for host in ["evil.example:8642", "192.168.1.50.evil.example", "1.2.3.4.5", "999.1.1.1", "localhost.evil.example", "ts.net.evil.example"] {
            #expect(!local(host), "\(host)")
        }
        #expect(local("radio.example.org", ["Radio.example.org"]))      // a reverse proxy's name, allowed by hand
    }

    @Test func recognisesTailscaleAddresses() {
        #expect(Tailnet.isTailscale("100.100.1.2"))
        #expect(Tailnet.isTailscale("100.64.0.1"))
        #expect(Tailnet.isTailscale("100.127.255.254"))
        #expect(!Tailnet.isTailscale("100.128.0.1"))
        #expect(!Tailnet.isTailscale("100.63.0.1"))
        #expect(!Tailnet.isTailscale("192.168.1.20"))
        #expect(!Tailnet.isTailscale("100.100.1"))
    }

    @Test func recognisesMagicDNSNames() {
        #expect(Tailnet.magicDNSName("my-mac.tailnet-1234.ts.net.") == "my-mac.tailnet-1234.ts.net")
        #expect(Tailnet.magicDNSName("My-Mac.Tailnet-1234.TS.NET") == "my-mac.tailnet-1234.ts.net")
        #expect(Tailnet.magicDNSName("2.1.100.100.in-addr.arpa") == nil)
        #expect(Tailnet.magicDNSName("tailnet-1234.ts.net") == nil)
        #expect(Tailnet.magicDNSName("a.b.tailnet-1234.ts.net") == nil)
        #expect(Tailnet.magicDNSName("mac..ts.net") == nil)
        #expect(Tailnet.magicDNSName("mac.local") == nil)
    }

    @Test func readsTheNameFromTailscaleStatus() {
        let json = #"{"BackendState":"Running","Self":{"HostName":"my-mac","DNSName":"my-mac.tailnet-1234.ts.net.","TailscaleIPs":["100.100.1.2"]}}"#
        #expect(Tailnet.magicDNSName(statusJSON: Data(json.utf8)) == "my-mac.tailnet-1234.ts.net")
        #expect(Tailnet.magicDNSName(statusJSON: Data(#"{"BackendState":"Stopped","Self":{"DNSName":""}}"#.utf8)) == nil)
        #expect(Tailnet.magicDNSName(statusJSON: Data(#"{"BackendState":"NoState"}"#.utf8)) == nil)
        #expect(Tailnet.magicDNSName(statusJSON: Data("not json".utf8)) == nil)
    }

    @Test func pageAndFiles() {
        #expect(route("GET", "/remote/abc123/") == .page)
        #expect(route("GET", "/remote/abc123") == .page)
        #expect(route("GET", "/remote/abc123/manifest.webmanifest") == .manifest)
        #expect(route("GET", "/remote/abc123/icon.png") == .icon)
        #expect(route("GET", "/remote/abc123/api/state") == .state)
    }

    @Test func needsTheToken() {
        #expect(route("GET", "/remote/wrong/") == nil)
        #expect(route("GET", "/remote/abc1234/") == nil)
        #expect(route("GET", "/remote/") == nil)
        #expect(RemoteRoutes.route(HTTPRequest(path: "/remote//"), token: "") == nil)
    }

    @Test func commandsOnlyByPost() {
        #expect(route("GET", "/remote/abc123/api/toggle") == nil)
        #expect(route("POST", "/remote/abc123/api/toggle") == .command(.toggle))
        #expect(route("POST", "/remote/abc123/api/station?id=bbc_6music") == .command(.station("bbc_6music")))
        #expect(route("POST", "/remote/abc123/api/station") == nil)
        #expect(route("POST", "/remote/abc123/api/speaker?id=cast:Kitchen") == .command(.speaker("cast:Kitchen")))
        #expect(route("POST", "/remote/abc123/api/notnews") == .command(.notNews))
        #expect(route("POST", "/remote/abc123/api/gotthrough") == .command(.newsGotThrough))
        #expect(route("POST", "/remote/abc123/api/reboot") == nil)
        #expect(route("POST", "/remote/abc123/") == nil)
    }

    @Test func volumeIsClamped() {
        #expect(route("POST", "/remote/abc123/api/volume?v=0.25") == .command(.volume(0.25)))
        #expect(route("POST", "/remote/abc123/api/volume?v=7") == .command(.volume(1)))
        #expect(route("POST", "/remote/abc123/api/volume?v=-1") == .command(.volume(0)))
        #expect(route("POST", "/remote/abc123/api/volume?v=nan") == nil)
        #expect(route("POST", "/remote/abc123/api/volume") == nil)
    }

    @Test func earlierCommands() {
        #expect(route("POST", "/remote/abc123/api/mode?m=earlier") == .command(.earlier(true)))
        #expect(route("POST", "/remote/abc123/api/mode?m=live") == .command(.earlier(false)))
        #expect(route("POST", "/remote/abc123/api/mode?m=later") == nil)
        #expect(route("POST", "/remote/abc123/api/mode") == nil)
        #expect(route("GET", "/remote/abc123/api/mode?m=earlier") == nil)
        #expect(route("POST", "/remote/abc123/api/schedule") == .command(.reloadSchedule))
        #expect(route("GET", "/remote/abc123/api/schedule") == nil)
    }

    @Test func daysStayWithinTheLastMonth() {
        #expect(route("POST", "/remote/abc123/api/day?d=0") == .command(.day(0)))
        #expect(route("POST", "/remote/abc123/api/day?d=\(OnDemand.days - 1)") == .command(.day(OnDemand.days - 1)))
        #expect(route("POST", "/remote/abc123/api/day?d=\(OnDemand.days)") == nil)
        #expect(route("POST", "/remote/abc123/api/day?d=-1") == nil)
        #expect(route("POST", "/remote/abc123/api/day?d=1.5") == nil)
        #expect(route("POST", "/remote/abc123/api/day") == nil)
        #expect(route("GET", "/remote/abc123/api/day?d=1") == nil)
    }

    @Test func programmesNeedAPlainID() {
        #expect(route("POST", "/remote/abc123/api/programme?id=p0lxz91z") == .command(.programme("p0lxz91z")))
        #expect(route("GET", "/remote/abc123/api/programme?id=p0lxz91z") == nil)
        #expect(route("POST", "/remote/abc123/api/programme") == nil)
        #expect(route("POST", "/remote/abc123/api/programme?id=") == nil)
        #expect(route("POST", "/remote/abc123/api/programme?id=a%2Fb") == nil)
        #expect(route("POST", "/remote/abc123/api/programme?id=%3Cb%3E") == nil)
        #expect(route("POST", "/remote/abc123/api/programme?id=\(String(repeating: "a", count: 33))") == nil)
    }

    @Test func stateCarriesEarlier() throws {
        var s = RemoteState()
        s.mode = "earlier"
        var e = RemoteState.EarlierItem()
        e.programmes = [.init(id: "p1", title: "T", detail: "2 h 0 min", time: "10:00", image: nil, playable: true, onNow: false, chosen: true, playing: false)]
        s.earlier = e
        s.replay = .init(heard: 0.3, analysed: 0.4, news: [[0, 0.02]], position: "36:00 of 2 h 0 min", skipped: nil)
        let back = try JSONDecoder().decode(RemoteState.self, from: RemoteRoutes.json(s).body)
        #expect(back == s)
        #expect(back.earlier?.lastDay == OnDemand.days - 1)
    }

    @Test func serverRoutesLiveUnderApp() {
        let app = { (method: String, target: String) in
            RemoteRoutes.route(HTTPRequest(requestLine: "\(method) \(target) HTTP/1.1")!, token: self.token, prefix: RemoteRoutes.appPrefix)
        }
        #expect(app("GET", "/app/abc123/") == .page)
        #expect(app("GET", "/app/abc123/api/events") == .events)
        #expect(app("POST", "/app/abc123/api/events") == nil)
        #expect(app("POST", "/app/abc123/api/play") == .command(.play))
        #expect(app("GET", "/remote/abc123/") == nil)
        #expect(route("GET", "/app/abc123/") == nil)
        let html = String(decoding: RemoteRoutes.page(token: token, prefix: RemoteRoutes.appPrefix, files: files).body, as: UTF8.self)
        #expect(html.contains(#"<base href="/app/abc123/">"#))
    }

    @Test func settingsAreChecked() {
        #expect(route("POST", "/remote/abc123/api/setting?k=delay&v=90") == .command(.setting(.delay(90))))
        #expect(route("POST", "/remote/abc123/api/setting?k=delay&v=67") == .command(.setting(.delay(65))))
        #expect(route("POST", "/remote/abc123/api/setting?k=delay&v=30") == nil)     // below the shortest delay
        #expect(route("POST", "/remote/abc123/api/setting?k=delay&v=20") == nil)
        #expect(route("POST", "/remote/abc123/api/setting?k=delay&v=601") == nil)
        #expect(route("POST", "/remote/abc123/api/setting?k=delay&v=nan") == nil)
        #expect(route("POST", "/remote/abc123/api/setting?k=muteNews&v=0") == .command(.setting(.muteNews(false))))
        #expect(route("POST", "/remote/abc123/api/setting?k=shadowMode&v=yes") == nil)
        #expect(route("POST", "/remote/abc123/api/setting?k=jingleOnly&v=1") == .command(.setting(.jingleOnly(true))))
        #expect(route("POST", "/remote/abc123/api/setting?k=forgetJingle") == .command(.setting(.forgetJingle)))
        #expect(route("POST", "/remote/abc123/api/setting?k=bitrate&v=128") == .command(.setting(.bitrate(128_000))))
        #expect(route("POST", "/remote/abc123/api/setting?k=bitrate&v=96") == nil)
        #expect(route("POST", "/remote/abc123/api/setting?k=ambience&v=ocean") == .command(.setting(.ambience("ocean"))))
        #expect(route("POST", "/remote/abc123/api/setting?k=ambience&v=..%2Fetc") == nil)
        #expect(route("POST", "/remote/abc123/api/setting?k=port&v=80") == nil)
        #expect(route("GET", "/remote/abc123/api/setting?k=muteNews&v=0") == nil)
        #expect(route("POST", "/remote/abc123/api/resetlink") == .command(.resetLink))
        #expect(route("GET", "/remote/abc123/api/resetlink") == nil)
    }

    @Test func pageCarriesItsBase() {
        let html = String(decoding: RemoteRoutes.page(token: token, files: files).body, as: UTF8.self)
        #expect(html.contains(#"<base href="/remote/abc123/">"#))
        #expect(!html.contains("__BASE__"))
    }

    /// iOS 27 shows a letter tile for a fetched apple-touch-icon, so the page carries it inline.
    @Test func pageCarriesItsTouchIcon() {
        let html = String(decoding: RemoteRoutes.page(token: token, touchIcon: Data([1, 2, 3]), files: files).body, as: UTF8.self)
        #expect(html.contains(#"<link rel="apple-touch-icon" sizes="180x180" href="data:image/png;base64,AQID">"#))
        #expect(html.contains(#"<link rel="icon" href="icon.png">"#))
        #expect(!html.contains("__TOUCH_ICON__"))
        let plain = String(decoding: RemoteRoutes.page(token: token, files: files).body, as: UTF8.self)
        #expect(plain.contains(#"<link rel="apple-touch-icon" sizes="180x180" href="icon.png">"#))
    }

    @Test func pageAndAssetsComeFromFiles() throws {
        #expect(route("GET", "/remote/abc123/app.js") == .asset("app.js"))
        #expect(route("GET", "/remote/abc123/app.css") == .asset("app.css"))
        #expect(route("POST", "/remote/abc123/app.js") == nil)
        #expect(route("GET", "/remote/abc123/other.js") == nil)
        let html = String(decoding: RemoteRoutes.page(token: token, files: files).body, as: UTF8.self)
        #expect(html.contains(#"<meta name="interlude-version" content="\#(files.version)">"#))
        #expect(RemoteRoutes.asset("app.css", files: files).contentType.hasPrefix("text/css"))
        #expect(RemoteRoutes.asset("app.js", files: files).status == 200)
    }

    /// An override folder replaces a file, a change to it shows in the version, and removing it brings the bundled one back.
    @Test func overridesWinAndChangeTheVersion() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let layered = WebFiles(folders: [dir] + files.folders)
        let before = layered.version
        let css = dir.appendingPathComponent("app.css")
        try Data("body{}".utf8).write(to: css)
        #expect(layered.data("app.css") == Data("body{}".utf8))
        #expect(layered.version != before)
        try FileManager.default.removeItem(at: css)
        #expect(layered.data("app.css") == files.data("app.css"))
        #expect(layered.version == before)
        #expect(layered.url("../secret") == nil)
    }

    @Test func newCommandsAndSettings() {
        let id = "8D3F2C1A-0B4E-4C5D-9E6F-7A8B9C0D1E2F"
        #expect(route("POST", "/remote/abc123/api/favourite?id=bbc_6music") == .command(.favourite("bbc_6music")))
        #expect(route("POST", "/remote/abc123/api/wrong?id=\(id)") == .command(.wrong(id)))
        #expect(route("POST", "/remote/abc123/api/wrong?id=nope") == nil)
        #expect(route("POST", "/remote/abc123/api/welcomed") == .command(.welcomed))
        #expect(route("GET", "/remote/abc123/api/quit") == nil)
        #expect(route("POST", "/remote/abc123/api/setting?k=maxMute&v=12") == .command(.setting(.maxMute(12))))
        #expect(route("POST", "/remote/abc123/api/setting?k=maxMute&v=30") == nil)
        #expect(route("POST", "/remote/abc123/api/setting?k=slots&v=30,%200,%2030") == .command(.setting(.slots([0, 30]))))
        #expect(route("POST", "/remote/abc123/api/setting?k=slots&v=60") == nil)
        #expect(route("POST", "/remote/abc123/api/setting?k=port&v=9000") == .command(.setting(.port(9000))))
        #expect(route("GET", "/remote/abc123/qr.png") == .qr)
    }

    /// Only the Mac's own panel may change the Mac's settings, save diagnostics or quit.
    @Test func macOnlyCommands() {
        #expect(RemoteCommand.quit.macOnly && RemoteCommand.diagnostics.macOnly)
        #expect(RemoteCommand.setting(.port(9000)).macOnly && RemoteCommand.setting(.remote(true)).macOnly)
        #expect(!RemoteCommand.setting(.delay(60)).macOnly && !RemoteCommand.favourite("x").macOnly && !RemoteCommand.toggle.macOnly)
        let panel = RemoteRoutes.route(HTTPRequest(requestLine: "POST /panel/abc123/api/quit HTTP/1.1")!, token: token, prefix: RemoteRoutes.panelPrefix)
        #expect(panel == .command(.quit))
    }

    @Test func newsCardWording() {
        var p = StationProfile()
        #expect(RemoteState.NewsItem.describe(p, kind: .music, earlier: false, ambience: "silence").detail == "Silences bulletins until the music returns.")
        #expect(RemoteState.NewsItem.describe(p, kind: .music, earlier: true, ambience: "silence").title == "Skip news")
        let speech = RemoteState.NewsItem.describe(p, kind: .speech, earlier: false, ambience: "silence")
        #expect(!speech.available && !speech.on)
        p.muteNews = false
        #expect(RemoteState.NewsItem.describe(p, kind: .music, earlier: false, ambience: "ocean").detail == "Off. Bulletins will play.")
    }

    @Test func recentMutesNewestFirstAtMostSix() {
        var blocks = (0..<8).map { NewsBlock(start: 1_000_000 + Double($0) * 1800, end: 1_000_000 + Double($0) * 1800 + 75, evidence: "t") }
        blocks[1].falseStart = true
        blocks[2].end = nil
        let list = RemoteState.RecentItem.list(blocks)
        #expect(list.count == 6)
        #expect(list[0].length == "1 min 15 s" && list[0].kind == "done")
        #expect(list[1].kind == "notNews" && list[2].kind == "open" && list[2].length == "muting now")
    }

    @Test func tokensAreLongAndFresh() {
        let a = RemoteRoutes.newToken(), b = RemoteRoutes.newToken()
        #expect(a.count == 32 && a != b)
    }

    @Test func timesAreWordedTheSameEverywhere() {
        #expect(Wording.clock(371) == "6:11")
        #expect(Wording.clock(3723) == "1:02:03")
        #expect(Wording.clock(-5) == "0:00")
        #expect(Wording.duration(2700) == "45 min")
        #expect(Wording.duration(7200) == "2 h 0 min")
        #expect(Wording.dayTitle(daysAgo: 0) == "Today" && Wording.dayTitle(daysAgo: 1) == "Yesterday")
        #expect(Wording.footer(delaySeconds: 63, replay: nil) == "About 65 seconds behind live")
    }

    @Test func replayProgressIsDescribed() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let programme = Programme(id: "p0", title: "Show", subtitle: nil, start: start, end: start.addingTimeInterval(7200), imageURL: nil)
        var progress = ReplayStatus(programme: programme, heard: start.addingTimeInterval(2400), analysedThrough: start.addingTimeInterval(3600))
        progress.skipCount = 2; progress.skippedSeconds = 371
        progress.news = [start.addingTimeInterval(-60)...start.addingTimeInterval(720)]
        let item = RemoteState.ReplayItem.describe(progress)
        #expect(item.position == "40:00 of 2 h 0 min")
        #expect(item.skipped == "2 bulletins skipped · 6:11")
        #expect(abs(item.heard - 1.0 / 3) < 1e-9 && item.analysed == 0.5)
        #expect(item.news == [[0, 0.1]])                                   // clamped to the programme
    }

    @Test func earlierListMarksChosenAndPlaying() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let older = Programme(id: "a", title: "Older", subtitle: "Sub", start: now.addingTimeInterval(-7200), end: now.addingTimeInterval(-3600), imageURL: nil)
        let onNow = Programme(id: "b", title: "On now", subtitle: nil, start: now.addingTimeInterval(-600), end: now.addingTimeInterval(3000), imageURL: nil)
        let item = RemoteState.EarlierItem.describe(day: 0, programmes: [onNow, older], loading: true, problem: "ignored",
                                                    chosen: older, playing: onNow, now: now)
        #expect(!item.loading && item.problem == nil)                     // a list on show isn't replaced by a spinner
        #expect(item.programmes.map(\.onNow) == [true, false])
        #expect(item.programmes.map(\.chosen) == [false, true])
        #expect(item.programmes.map(\.playing) == [true, false])
        let empty = RemoteState.EarlierItem.describe(day: 2, programmes: [], loading: true, problem: "No schedule", chosen: nil, playing: nil, now: now)
        #expect(empty.loading && empty.problem == "No schedule" && empty.day == 2)
    }
}
