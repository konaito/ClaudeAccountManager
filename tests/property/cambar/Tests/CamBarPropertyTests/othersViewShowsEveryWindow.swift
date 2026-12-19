// issue #105: メニューの Claude の表の下に、Codex・agy・Grok のプランの使用枠（cam others --json）を出す。
// 不具合の直しではないので bugs.toml には載せない。
// 性質:
// - 使用率の分からない枠は「不明」と出し、0% にしない。分かる枠は使用率を出す
// - 取れなかった製品（unknown）は「不明」と理由を出す
// - リセット時刻を過ぎた控えの枠には「リセット時刻を過ぎた控え」と出す
// - リセット回数の残りは 0 より多いときだけ「リセット残り N」と出す
// - 知らない JSON（raw）は「未解釈の JSON」と一緒にそのまま出す
// - そのほかの取得が失敗しても、Claude の表は消えない
// - 取得に失敗して前回の値を出している間に、リセット時刻を過ぎた枠は、0% と「リセット時刻を過ぎた控え」にする
// entrance: OthersView MenuContent
import Foundation
import PropertyBased
import SwiftUI
import Testing
import ViewInspector

@testable import CamBar

struct OtherWindowSpec: Sendable, CustomStringConvertible {
    var name: String
    var used: Double?
    var resetsAt: Double?
    var resetPassed: Bool

    var description: String { "\(name)(used=\(used.map { String($0) } ?? "nil") passed=\(resetPassed))" }
}

struct OtherProductSpec: Sendable, CustomStringConvertible {
    var id: String
    var status: String
    var reason: String?
    var groups: [[OtherWindowSpec]]
    var resetCredits: Int?
    var raw: String?

    var description: String {
        "\(id)(status=\(status) reason=\(reason ?? "nil") credits=\(resetCredits.map(String.init) ?? "nil") raw=\(raw ?? "nil") groups=\(groups))"
    }

    func json(now: Double) -> [String: Any] {
        var o: [String: Any] = ["id": id, "name": id, "status": status]
        o["reason"] = reason ?? NSNull()
        o["as_of"] = status == "unknown" ? NSNull() : now - 30
        o["plan"] = NSNull()
        o["reset_credits"] = resetCredits ?? NSNull()
        o["raw"] = raw ?? NSNull()
        o["groups"] = groups.enumerated().map { i, windows -> [String: Any] in
            [
                "id": "g\(i)",
                "name": NSNull(),
                "windows": windows.map { w -> [String: Any] in
                    [
                        "id": w.name,
                        "name": w.name,
                        "used_percent": w.used ?? NSNull(),
                        "resets_at": w.resetsAt ?? NSNull(),
                        "reset_passed": w.resetPassed,
                    ]
                },
            ]
        }
        return o
    }
}

let otherWindowGen = zip(
    Gen.element(of: ["5時間", "週次", "1日"]).map { $0! },
    percentGen.optional(valueRate: 0.7),
    Gen.int(in: 600...(8 * 86400)).optional(valueRate: 0.8),
    Gen.bool
).map { name, used, ahead, passed in
    // cam は控えのリセット時刻を過ぎた枠だけ、使用率を 0 にして印を付ける
    passed
        ? OtherWindowSpec(name: name, used: 0, resetsAt: Date().timeIntervalSince1970 - 60, resetPassed: true)
        : OtherWindowSpec(name: name, used: used, resetsAt: ahead.map { Date().timeIntervalSince1970 + Double($0) }, resetPassed: false)
}

let otherProductGen = zip(
    Gen.element(of: ["ok", "cached", "unknown"]).map { $0! },
    reasonGen,
    otherWindowGen.array(of: 0...3).array(of: 0...3),
    Gen.int(in: 0...3).optional(valueRate: 0.6),
    Gen.letterOrNumber.string(of: 1...10).map { "{\"raw\":\"" + $0 + "\"}" }.optional(valueRate: 0.3)
).map { status, reason, groups, credits, raw in
    status == "unknown"
        ? OtherProductSpec(id: "", status: status, reason: reason, groups: [], resetCredits: nil, raw: nil)
        : OtherProductSpec(id: "", status: status, reason: status == "cached" ? reason : nil, groups: groups, resetCredits: credits, raw: raw)
}

let othersGen = otherProductGen.array(of: 1...3).map { specs in
    specs.enumerated().map { i, s in
        var s = s
        s.id = "p\(i)"
        return s
    }
}

func others(_ specs: [OtherProductSpec]) throws -> Others {
    let now = Date().timeIntervalSince1970.rounded()
    let o: [String: Any] = ["fetched_at": now, "products": specs.map { $0.json(now: now) }]
    return try JSONDecoder().decode(Others.self, from: JSONSerialization.data(withJSONObject: o))
}

@MainActor
func texts<V: View>(_ view: V) throws -> [String] {
    try view.inspect().findAll(ViewType.Text.self).map { try $0.string() }
}

@MainActor
@Test func othersViewShowsEveryWindow() async {
    await propertyCheck(count: 100, input: othersGen) { specs in
        let t = try texts(OthersView(others: try others(specs), error: nil))
        let windows = specs.flatMap { $0.groups.flatMap { $0 } }
        let count = { (s: String) in t.filter { $0 == s }.count }

        #expect(count("不明") == windows.filter { $0.used == nil }.count, "使用率の分からない枠の「不明」の数が違う: \(specs) \(t)")
        #expect(count("0%") == windows.filter { $0.used.map { Int($0.rounded()) == 0 } ?? false }.count,
                "0% の数が、使用率が 0 の枠の数と違う: \(specs) \(t)")
        #expect(count("リセット時刻を過ぎた控え") == windows.filter(\.resetPassed).count, "リセット時刻を過ぎた控えの数が違う: \(specs) \(t)")
        for p in specs {
            if p.status == "unknown" {
                #expect(t.contains("不明  \(p.reason ?? "")"), "\(p.id) の不明と理由が無い: \(t)")
            }
            if p.status == "cached", let reason = p.reason {
                #expect(t.contains { $0.contains(reason) }, "\(p.id) の控えの理由が無い: \(t)")
            }
            if let raw = p.raw {
                #expect(t.contains(raw), "\(p.id) の生の JSON が無い: \(t)")
            }
        }
        #expect(count("未解釈の JSON") == specs.filter { $0.raw != nil }.count, "未解釈の JSON の数が違う: \(t)")
        let credits = specs.compactMap(\.resetCredits).filter { $0 > 0 }.map { "リセット残り \($0)" }
        #expect(t.filter { $0.hasPrefix("リセット残り") }.sorted() == credits.sorted(), "リセット残りが違う: \(specs) \(t)")
    }
}

@MainActor
@Test func claudeTableSurvivesOthersFailure() async {
    await propertyCheck(count: 50, input: zip(scenarioGen, reasonGen)) { input in
        let (s, failure) = input
        let usage = try s.usage()
        let now = Date()
        let t = try texts(MenuContent(usage: usage, error: nil, others: nil, othersError: failure, now: now))
        let claude = try texts(UsageView(usage: usage, error: nil, now: now))
        #expect(Array(t.prefix(claude.count)) == claude, "MenuContent の先頭が Claude の表と違う: \(t)")
        for a in s.accounts {
            #expect(t.contains(a.name) || t.contains("*" + a.name), "\(a.name) の行が消えた: \(t)")
        }
        #expect(t.contains(failure), "そのほかの失敗の理由が無い: \(t)")
    }
}

@MainActor
@Test func othersStartWithProductName() async {
    await propertyCheck(count: 50, input: zip(scenarioGen, othersGen)) { input in
        let (s, specs) = input
        let o = try others(specs)
        let t = try texts(OthersView(others: o, error: nil))
        #expect(t.first == specs.first?.id, "そのほかの先頭が製品名でない: \(t)")
        #expect(!t.contains { $0.contains("そのほか") || $0.hasPrefix("取得") }, "そのほかに見出しか取得の時刻がある: \(t)")

        let usage = try s.usage()
        let now = Date()
        let menu = MenuContent(usage: usage, error: nil, others: o, othersError: nil, now: now)
        let m = try texts(menu)
        let claude = try texts(UsageView(usage: usage, error: nil, now: now))
        #expect(m.count > claude.count && m[claude.count] == specs.first?.id, "Claude の表の直後が製品名でない: \(m)")
        #expect(try menu.inspect().findAll(ViewType.Divider.self).count == 1, "Claude の表とそのほかの間の線が1本でない")
    }
}

// 前回取れた値（リセット前の枠）を出したまま、そのほかの取得が失敗し、時間がたった
let staleOthersGen = zip(othersGen, Gen.int(in: 1...(10 * 86400)), reasonGen)

@MainActor
@Test func staleOthersAfterFailureAreReset() async {
    await propertyCheck(count: 100, input: staleOthersGen) { input in
        let (specs, elapsed, failure) = input
        let o = try others(specs)
        let later = Date().addingTimeInterval(Double(elapsed))
        let t = try texts(OthersView(others: o, error: failure, now: later))
        let windows = o.products.flatMap { ($0.groups ?? []).flatMap { $0.windows ?? [] } }
        let isPassed = { (w: OtherWindow) in w.reset_passed == true || (w.resets_at.map { $0 <= later.timeIntervalSince1970 } ?? false) }
        let shownZero = { (w: OtherWindow) in isPassed(w) || (w.used_percent.map { Int($0.rounded()) == 0 } ?? false) }
        #expect(t.filter { $0 == "リセット時刻を過ぎた控え" }.count == windows.filter(isPassed).count, "リセット時刻を過ぎた枠の数が違う: \(specs) \(t)")
        #expect(t.filter { $0 == "0%" }.count == windows.filter(shownZero).count, "0% の数が違う: \(specs) \(t)")
        #expect(t.filter { $0 == "不明" }.count == windows.filter { !isPassed($0) && $0.used_percent == nil }.count, "不明の数が違う: \(specs) \(t)")
        #expect(t.contains(failure), "取得の失敗の理由が無い: \(t)")
    }
}
