// P20（6b3043b、#21）: 前日以前に取った控えの時刻を、日付なしの H:mm で出した。
// 性質: 控えを取った日が今日でなければ、「時点の値」に月日が付く。
// 直す前の版の UsageView には now が無いので、UsageView(usage:error:) で作り、今日は実際の今日（Date()）にする。
// entrance: UsageView
import Foundation
import PropertyBased
import Testing
import ViewInspector

@testable import CamBar

// fetched_at を今にし、どれか1つのコマンドを、今日より前（1秒〜30日前）に取った cached の控えにする
let notTodayGen = zip(scenarioGen, Gen.int(in: 0...4), Gen.int(in: 1...(30 * 86400))).map { s, k, before in
    var s = s
    let now = Date().timeIntervalSince1970.rounded(.down)
    let startOfToday = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970
    s.fetchedAt = now
    let i = k % s.accounts.count
    s.accounts[i].status = "cached"
    s.accounts[i].asOfAgo = Int(now - startOfToday) + before
    return s
}

@MainActor
@Test func asOfHasDateWhenNotToday() async {
    await propertyCheck(count: 100, input: notTodayGen) { s in
        let view = UsageView(usage: try s.usage(), error: nil)
        let rows = try renderedRows(view, names: s.accounts.map { $0.name })
        let today = Date()
        for a in s.accounts where a.status == "cached" {
            guard let ago = a.asOfAgo else { continue }
            let asOf = Date(timeIntervalSince1970: s.fetchedAt - Double(ago))
            guard !Calendar.current.isDate(asOf, inSameDayAs: today) else { continue }
            let c = Calendar.current.dateComponents([.month, .day], from: asOf)
            let label = rows[a.name]?.nameColumn.first { $0.hasSuffix(" 時点の値") }
            #expect(label?.hasPrefix("\(c.month!)/\(c.day!) ") == true,
                    "\(a.name) の控えは \(c.month!)/\(c.day!) のものだが、「\(label ?? "nil")」と出た（\(s)）")
        }
    }
}
