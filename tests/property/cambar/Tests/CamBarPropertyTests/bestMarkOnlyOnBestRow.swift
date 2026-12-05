// P02（d47f4b6、PR #7）: メニューで、cam auto が選ぶコマンドを一番上の「cam auto → X」の行と太字で2回出していた。
// 性質: メニューの中身に「cam auto →」の行は無く、best のコマンドの行だけに「*名前」が出る。
// entrance: UsageView
import PropertyBased
import Testing
import ViewInspector

@testable import CamBar

@MainActor
@Test func bestMarkOnlyOnBestRow() async {
    await propertyCheck(count: 100, input: scenarioGen) { s in
        let view = UsageView(usage: try s.usage(), error: nil)
        let texts = try allTexts(view)
        #expect(!texts.contains { $0.contains("cam auto →") }, "メニューに「cam auto →」の行がある: \(texts)")
        let rows = try renderedRows(view, names: s.accounts.map { $0.name })
        #expect(rows.count == s.accounts.count, "コマンドの行が足りない: \(texts)")
        for a in s.accounts {
            let shown = rows[a.name]?.nameColumn.first
            let want = a.name == s.best ? "*" + a.name : a.name
            #expect(shown == want, "\(a.name) の名前の欄が \(shown ?? "nil")（best=\(s.best ?? "nil")）")
        }
        let marked = texts.filter { $0.hasPrefix("*") }
        #expect(marked.count == (s.best == nil ? 0 : 1), "* の付いた文字列: \(marked)")
    }
}
