// CamBar の property test の道具（issue #48）。
// 直す前の版でもビルドできるよう、CamBar の型には JSON（cam usage --json の形）を decode して入り、
// UsageView(usage:error:) だけを作る。中の Text は ViewInspector で読む。
// Account と Usage のメンバーは版ごとに違うので、ここからは名前で触らない。
import Foundation
import PropertyBased
import SwiftUI
import Testing
import ViewInspector

@testable import CamBar

// 1つのコマンドの行の材料。JSON の項目と同じ名前にしてある
struct AccountSpec: Sendable, CustomStringConvertible {
    var name: String
    var status: String?
    var reason: String?
    // fetched_at から何秒前に取った控えか
    var asOfAgo: Int?
    var fiveHour: Double?
    var sevenDay: Double?

    var description: String {
        "\(name)(status=\(status ?? "nil") reason=\(reason ?? "nil") as_of=fetched_at-\(asOfAgo.map(String.init) ?? "nil") 5h=\(fiveHour.map { String($0) } ?? "nil") 7d=\(sevenDay.map { String($0) } ?? "nil"))"
    }
}

// cam usage --json の1件の材料
struct Scenario: Sendable, CustomStringConvertible {
    var accounts: [AccountSpec]
    var best: String?
    var choice: String?
    var fetchedAt: Double

    var description: String {
        "best=\(best ?? "nil") choice=\(choice ?? "nil") fetched_at=\(Int(fetchedAt)) accounts=\(accounts)"
    }

    func json() -> [String: Any] {
        var o: [String: Any] = [
            "fetched_at": fetchedAt,
            "accounts": accounts.map { a -> [String: Any] in
                var d: [String: Any] = ["name": a.name, "email": "\(a.name)@example.com"]
                d["status"] = a.status ?? NSNull()
                d["reason"] = a.reason ?? NSNull()
                d["as_of"] = a.asOfAgo.map { fetchedAt - Double($0) } ?? NSNull()
                d["five_hour"] = a.fiveHour ?? NSNull()
                d["seven_day"] = a.sevenDay ?? NSNull()
                d["five_hour_resets_at"] = a.fiveHour == nil ? NSNull() : fetchedAt + 3600
                d["seven_day_resets_at"] = a.sevenDay == nil ? NSNull() : fetchedAt + 86400 * 3
                return d
            },
        ]
        o["best"] = best ?? NSNull()
        o["choice"] = choice ?? NSNull()
        return o
    }

    func usage() throws -> Usage {
        try JSONDecoder().decode(Usage.self, from: JSONSerialization.data(withJSONObject: json()))
    }
}

// Gen.element は空の並びのとき nil を返すので、Optional で返ってくる（ここの並びは空でない）。
// JSON に項目を入れない（古い cam の形）ものは "-" で表し、生成した後で nil にする
let statuses = ["ok", "cached", "limited", "notoken", "error", "-"]
let choices = ["normal", "fallback", "none", "unknown", "-"]

func orNil(_ s: String) -> String? { s == "-" ? nil : s }

// reason は名前・email・ほかの文言と重ならないよう「理由:」で始める
let reasonGen = Gen.letterOrNumber.string(of: 1...12).map { "理由:" + $0 }

// 使用率。整数・端・小数を混ぜる
let percentGen = Gen.double(in: 0...130).map { ($0 * 10).rounded() / 10 }

let accountSpecGen = zip(
    Gen.element(of: statuses).map { $0! },
    reasonGen.optional(valueRate: 0.6),
    Gen.int(in: 0...(4 * 86400)).optional(valueRate: 0.8),
    percentGen.optional(valueRate: 0.8),
    percentGen.optional(valueRate: 0.8)
).map { status, reason, ago, five, seven in
    AccountSpec(name: "", status: orNil(status), reason: reason, asOfAgo: ago, fiveHour: five, sevenDay: seven)
}

// 名前は重ならないよう、英小文字の前置きに番号を付ける（ForEach の id が名前のため）
let scenarioGen = zip(
    accountSpecGen.array(of: 1...5),
    Gen.lowercaseLetter.string(of: 1...6),
    Gen.int(in: -1...4),
    Gen.element(of: choices).map { $0! },
    Gen.int(in: 0...(30 * 86400))
).map { specs, prefix, bestIndex, choice, ago in
    var accounts = specs
    for i in accounts.indices { accounts[i].name = "\(prefix)\(i)" }
    let best = bestIndex >= 0 && bestIndex < accounts.count ? accounts[bestIndex].name : nil
    // fetched_at は今より前（最大30日前）
    let fetchedAt = (Date().timeIntervalSince1970 - Double(ago)).rounded()
    return Scenario(accounts: accounts, best: best, choice: orNil(choice), fetchedAt: fetchedAt)
}

// 画面に出る全部の文字列
@MainActor
func allTexts(_ view: UsageView) throws -> [String] {
    try view.inspect().findAll(ViewType.Text.self).map { try $0.string() }
}

// 1つのコマンドの行。名前の列（VStack）の文字列と、その右の列の文字列に分ける
struct RenderedRow {
    let nameColumn: [String]
    let rest: [String]
}

// Grid の行のうち、名前の列が name か *name で始まるもの
@MainActor
func renderedRows(_ view: UsageView, names: [String]) throws -> [String: RenderedRow] {
    var out: [String: RenderedRow] = [:]
    for row in try view.inspect().findAll(ViewType.GridRow.self) {
        guard let stack = try? row.find(ViewType.VStack.self) else { continue }
        let left = try stack.findAll(ViewType.Text.self).map { try $0.string() }
        let all = try row.findAll(ViewType.Text.self).map { try $0.string() }
        guard let first = left.first else { continue }
        let name = first.hasPrefix("*") ? String(first.dropFirst()) : first
        guard names.contains(name) else { continue }
        // 名前の列の Text は行の先頭にまとまって並ぶ
        guard Array(all.prefix(left.count)) == left else {
            throw ReadError.unexpectedLayout("\(name) の行の並びが想定と違う: \(all)")
        }
        out[name] = RenderedRow(nameColumn: left, rest: Array(all.dropFirst(left.count)))
    }
    return out
}

enum ReadError: Error {
    case unexpectedLayout(String)
}
