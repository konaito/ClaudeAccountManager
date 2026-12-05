// P18（6b3043b、#21）: 控えの値（status cached）の行に、トークンの期限切れなどの理由（reason）を出さなかった。
// 性質: status cached で reason のあるコマンドは、メニューの中身にその reason が出る。
// 前提: そのコマンドを更新中でない（JSON に refreshing を入れない）。今の版は更新中のコマンドだけ、
// reason の代わりに「トークンを更新中…」を出す（#32）。bugs.toml の性質には、この前提が書かれていない。
// entrance: UsageView
import PropertyBased
import Testing
import ViewInspector

@testable import CamBar

// どれか1つのコマンドを、reason のある cached にする
let cachedWithReasonGen = zip(scenarioGen, Gen.int(in: 0...4), reasonGen).map { s, k, r in
    var s = s
    let i = k % s.accounts.count
    s.accounts[i].status = "cached"
    if s.accounts[i].reason == nil { s.accounts[i].reason = r }
    return s
}

@MainActor
@Test func cachedReasonIsShown() async {
    await propertyCheck(count: 100, input: cachedWithReasonGen) { s in
        let texts = try allTexts(UsageView(usage: try s.usage(), error: nil))
        for a in s.accounts where a.status == "cached" {
            guard let reason = a.reason else { continue }
            #expect(texts.contains(reason), "\(a.name) の reason「\(reason)」が出ていない: \(texts)")
        }
    }
}
