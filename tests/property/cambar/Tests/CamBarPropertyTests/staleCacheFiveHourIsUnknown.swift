// P21（b4d25eb、#21）: 5時間より前に取った控えの5時間枠を 0% と出し、使えるように見えた。
// 性質: fetched_at から見て5時間（18000 秒）より前の控えの行は、5時間枠に % を出さず「不明」と出す。
// 対照として、5時間以内の控えの行は5時間枠に % を出すことも確かめる（main.swift の staleSeconds が試験の写しで
// 18000 になっているかの確かめを兼ねる。run.sh の「main.swift から移した定数」を参照）。
// entrance: UsageView
import PropertyBased
import Testing
import ViewInspector

@testable import CamBar

// どれか1つのコマンドを、5時間枠の値のある cached の控えにする。控えの古さは、境目（18000 秒）の前後か、広い範囲から選ぶ
let staleGen = zip(scenarioGen, Gen.int(in: 0...4), Gen.bool, Gen.int(in: 17990...18010), Gen.int(in: 0...(4 * 86400)),
                   percentGen).map { s, k, nearEdge, edge, wide, five in
    var s = s
    let i = k % s.accounts.count
    s.accounts[i].status = "cached"
    s.accounts[i].asOfAgo = nearEdge ? edge : wide
    if s.accounts[i].fiveHour == nil { s.accounts[i].fiveHour = five }
    return s
}

@MainActor
@Test func staleCacheFiveHourIsUnknown() async {
    await propertyCheck(count: 100, input: staleGen) { s in
        let rows = try renderedRows(UsageView(usage: try s.usage(), error: nil), names: s.accounts.map { $0.name })
        for a in s.accounts where a.status == "cached" && a.fiveHour != nil {
            guard let ago = a.asOfAgo else { continue }
            // 名前の列の右の最初の欄が5時間枠
            let five = rows[a.name]?.rest.first
            if ago > 18000 {
                #expect(five == "不明", "\(ago) 秒前の控え（5h=\(a.fiveHour!)）の5時間枠が「\(five ?? "nil")」（\(s)）")
            } else {
                #expect(five?.hasSuffix("%") == true, "\(ago) 秒前の控えの5時間枠が「\(five ?? "nil")」（\(s)）")
            }
        }
    }
}
