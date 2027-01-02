import AppKit
import XCTest
@testable import SmartBar

final class WordsTests: XCTestCase {
    private func sources() throws -> [(String, String)] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/SmartBar").standardizedFileURL
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)!.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 10)
        return try files.map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
    }

    func testEveryKeyInTheCodeHasWords() throws {
        let pattern = try NSRegularExpression(pattern: #"\bL\("([A-Za-z.]+)""#)
        for (file, text) in try sources() {
            for m in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                let key = String(text[Range(m.range(at: 1), in: text)!])
                if key.hasSuffix(".") { continue } // put together at run time, for example "pane." + name
                XCTAssertNotNil(STRINGS[key], "\(key) in \(file)")
            }
        }
        for pane in Pane.allCases { XCTAssertNotNil(STRINGS["pane." + pane.rawValue]) }
        for key in ["welcome.see", "welcome.talk", "welcome.private"] { XCTAssertNotNil(STRINGS[key + ".note"]) }
    }

    func testNoWordsAreLeftOver() throws {
        let all = try sources().filter { $0.0 != "I18n.swift" }.map(\.1).joined()
        for key in STRINGS.keys where !key.hasPrefix("pane.") && !key.hasPrefix("welcome.") {
            XCTAssertTrue(all.contains("\"\(key)\""), "\(key) is not used")
        }
    }

    func testLanguagesHaveTheSameBlanks() {
        func blanks(_ s: String) -> [String] {
            var out: [String] = [], rest = Substring(s)
            while let i = rest.firstIndex(of: "%") {
                out.append(String(rest[i...].prefix(2)))
                rest = rest[rest.index(i, offsetBy: 2)...]
            }
            return out
        }
        for (key, words) in STRINGS {
            XCTAssertFalse(words.en.isEmpty || words.zh.isEmpty || words.fr.isEmpty, key)
            XCTAssertEqual(blanks(words.en), blanks(words.zh), key)
            XCTAssertEqual(blanks(words.en), blanks(words.fr), key)
        }
    }

    func testChosenLanguageIsUsed() {
        defer { langOverride = .system }
        langOverride = .zh
        XCTAssertEqual(L("bots.add"), "添加机器人")
        XCTAssertEqual(L("bots.online", 3, 4), "3 / 4 在线")
        langOverride = .fr
        XCTAssertEqual(L("add.joined", "Claude"), "Claude est connecté")
    }
}

final class ConnectorTests: XCTestCase {
    private var file = ""

    override func setUpWithError() throws {
        let folder = NSTemporaryDirectory() + "smartbar-" + UUID().uuidString
        file = folder + "/some app/settings.json"
        addTeardownBlock { try? FileManager.default.removeItem(atPath: folder) }
    }

    private func write(_ text: String) throws {
        try FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try text.write(toFile: file, atomically: true, encoding: .utf8)
    }

    private func read(_ path: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as? [String: Any])
    }

    func testAddsItselfAndKeepsEverythingElse() throws {
        try write(#"{"theme":"dark","mcpServers":{"files":{"command":"npx","args":["-y","x/y"]}}}"#)
        try AppConnector.edit(file) { $0["smartbar"] = ["command": "/bin/smartbar"] }
        let after = try read(file)
        XCTAssertEqual(after["theme"] as? String, "dark")
        let servers = try XCTUnwrap(after["mcpServers"] as? [String: [String: Any]])
        XCTAssertEqual(servers["files"]?["args"] as? [String], ["-y", "x/y"])
        XCTAssertEqual(servers["smartbar"]?["command"] as? String, "/bin/smartbar")
        let backup = try read(file + ".before-smartbar")
        XCTAssertNil((backup["mcpServers"] as? [String: Any])?["smartbar"])

        try AppConnector.edit(file) { $0["smartbar"] = nil }
        XCTAssertEqual(Set(try XCTUnwrap(read(file)["mcpServers"] as? [String: Any]).keys), ["files"])
    }

    func testStartsAFileThatDoesNotExistYet() throws {
        try AppConnector.edit(file) { $0["smartbar"] = ["command": "x"] }
        XCTAssertNotNil((try read(file)["mcpServers"] as? [String: Any])?["smartbar"])
        let mode = try FileManager.default.attributesOfItem(atPath: file)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600) // it holds a key
    }

    func testNeverOverwritesAFileItCannotRead() throws {
        let text = "{ // a comment\n \"mcpServers\": {} }"
        try write(text)
        XCTAssertThrowsError(try AppConnector.edit(file) { $0["smartbar"] = [:] as [String: Any] })
        XCTAssertEqual(try String(contentsOfFile: file, encoding: .utf8), text)
    }

    func testFollowsALinkInsteadOfReplacingIt() throws {
        try write("{}")
        let link = (file as NSString).deletingLastPathComponent + "/link.json"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: file)
        try AppConnector.edit(link) { $0["smartbar"] = ["command": "x"] }
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link), file)
        XCTAssertNotNil((try read(file)["mcpServers"] as? [String: Any])?["smartbar"])
    }
}

final class SmallPartsTests: XCTestCase {
    func testReadableIDs() {
        XCTAssertEqual(InviteMaker.latinID("Claude"), "claude")
        XCTAssertEqual(InviteMaker.latinID("小助手"), "xiao-zhu-shou")
        XCTAssertEqual(InviteMaker.latinID("Élodie & Co"), "elodie-co")
        XCTAssertEqual(InviteMaker.latinID("3PO"), "po")
        XCTAssertEqual(InviteMaker.latinID("🤖"), "")
    }

    func testNearbyAddressesSkipTheProxy() {
        for host in ["127.0.0.1", "localhost", "192.168.1.9", "10.0.0.4", "172.20.1.1", "studio.local"] { XCTAssertTrue(HubClient.isNearby(host), host) }
        for host in ["hub.example.com", "8.8.8.8", "172.32.0.1", "10.0.0.4.example.com"] { XCTAssertFalse(HubClient.isNearby(host), host) }
    }

    func testQRCodeIsReadable() throws {
        let link = "http://192.168.1.20:8799/join/k7qf3mxp9trvw2hd"
        let image = try XCTUnwrap(QRCode.image(for: link))
        let big = NSImage(size: NSSize(width: 400, height: 400), flipped: false) { rect in
            NSColor.white.setFill(); rect.fill()
            NSGraphicsContext.current?.imageInterpolation = .none
            image.draw(in: rect.insetBy(dx: 40, dy: 40))
            return true
        }
        let cg = try XCTUnwrap(big.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        let found = detector?.features(in: CIImage(cgImage: cg)).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        XCTAssertEqual(found, [link])
    }

    func testLettersAndSymbolsSitInTheMiddle() throws {
        for glyph in ["C", "Q", "g", "小", "É"] + BotKind.known.map(\.glyph) {
            let side: CGFloat = 64
            let image = glyphImage(glyph, color: .white, side: side)
            let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
            NSGraphicsContext.restoreGraphicsState()
            var xs: [Int] = [], ys: [Int] = []
            for x in 0..<64 { for y in 0..<64 where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.3 { xs.append(x); ys.append(y) } }
            XCTAssertFalse(xs.isEmpty, "\(glyph) is invisible")
            XCTAssertEqual(Double(xs.min()! + xs.max()!) / 2, 31.5, accuracy: 1.5, "\(glyph) is off to the side")
            XCTAssertEqual(Double(ys.min()! + ys.max()!) / 2, 31.5, accuracy: 1.5, "\(glyph) is too high or too low")
        }
    }

    func testInvitesFromTheHubAreUnderstood() throws {
        let place = #"{"url":"u","command":"c","instructions":"i","mcp":"{}"}"#
        let json = #"{"code":"k","id":"claude","name":"Claude","color":"\#u{23}E8875F","glyph":"C","token":"t","expires":"2027","here":\#(place),"nearby":null,"public":null}"#
        let invite = try HubClient.decoder.decode(Invite.self, from: Data(json.utf8))
        XCTAssertEqual(invite.here.command, "c")
        XCTAssertNil(invite.nearby)
        let info = try HubClient.decoder.decode(HubInfo.self, from: Data(##"{"version":"1.1.0","name":"Mac","nearby":true,"nearby_locked":false,"nearby_url":"http://x","bonjour":"on","port":1}"##.utf8))
        XCTAssertEqual(info.nearbyUrl, "http://x")
    }

    func testBarKeepsOnePlaceWhenEmpty() {
        XCTAssertGreaterThanOrEqual(SLOTS, 1)
        XCTAssertGreaterThan(capsuleSize(.right).height, 30)
    }

    func testRemoteHubReadsOneAddressOrAList() throws {
        let one = try JSONDecoder().decode(RemoteHub.self, from: Data(#"{"url":"http://10.0.0.5:8799","token":"t","name":"Hub"}"#.utf8))
        XCTAssertEqual(one.orderedURLs, ["http://10.0.0.5:8799"])
        XCTAssertTrue(one.hideSelf)
        let many = try JSONDecoder().decode(RemoteHub.self, from: Data(#"{"urls":["http://10.0.0.5:8799","https://hub.example.com"],"token":"t","me":"owner"}"#.utf8))
        XCTAssertEqual(many.orderedURLs.first, "http://10.0.0.5:8799")
        XCTAssertEqual(many.url, "http://10.0.0.5:8799")
        XCTAssertEqual(many.me, "owner")
    }

    func testLocalLooksOverrideNameOrderAndHideSelf() {
        let people = [
            Participant(id: "owner", name: "owner", color: "#FFFFFF", glyph: "O", showOnBar: true, busyStyle: "arc"),
            Participant(id: "helper", name: "helper", color: "#FFFFFF", glyph: "H", showOnBar: true, busyStyle: "arc"),
            Participant(id: "scout", name: "scout", color: "#FFFFFF", glyph: "S", showOnBar: true, busyStyle: "arc"),
        ]
        let local: [[String: Any]] = [
            ["id": "scout", "name": "Scout", "color": "#112233", "glyph": "S", "order": 1, "show_on_bar": true],
            ["id": "helper", "name": "Helper", "order": 2],
        ]
        let shown = BarConfig.overlay(people, local: local, me: "owner", hideSelf: true)
        XCTAssertEqual(shown.map(\.id), ["scout", "helper", "owner"])
        XCTAssertEqual(shown[0].name, "Scout")
        XCTAssertEqual(shown[0].color, "#112233")
        XCTAssertFalse(shown[2].showOnBar)
    }

    func testManyBotsStayOnScreen() {
        for count in [25, 30] {
            let bots = (0..<count).map { BarBot(id: "bot\($0)", unread: $0 == 0 ? 2 : 0, busy: false, online: $0 < 3, pinned: false, group: "") }
            for layout in [BarLayout.automatic, .compact, .groups] {
                let slots = BarSlots.visible(bots, layout: layout, expandedGroup: nil, byActivity: true, screen: 900)
                XCTAssertLessThanOrEqual(BarSlots.barHeight(slots: slots.count), 900, "\(layout) \(count)")
                XCTAssertFalse(slots.isEmpty)
            }
            let classic = BarSlots.visible(bots, layout: .classic, expandedGroup: nil, byActivity: false, screen: 900)
            XCTAssertEqual(classic.count, count)
        }
        let ten = (0..<10).map { BarBot(id: "b\($0)", unread: 0, busy: false, online: true, pinned: false, group: "") }
        XCTAssertEqual(BarSlots.resolved(.automatic, count: 10), .classic)
        XCTAssertEqual(BarSlots.visible(ten, layout: .automatic, expandedGroup: nil, byActivity: false).count, 10)
    }

    func testLaunchAgentDetectsThisApp() {
        XCTAssertTrue(LaunchAgent.startsThisApp(["ProgramArguments": ["/Applications/SmartBar.app/Contents/MacOS/SmartBar"]]))
        XCTAssertFalse(LaunchAgent.startsThisApp(["ProgramArguments": ["/usr/bin/true"]]))
    }
}
