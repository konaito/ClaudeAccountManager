// issue #105: そのほかの見出しの行にあった取得の時刻を、メニューの「今すぐ更新」の直上の無効行に、Claude の更新時刻と並べて出す。
// 不具合の直しではないので bugs.toml には載せない。
// 期待の文は asOfText を呼ばずに書く。時刻は Calendar.current で作るので、機械のタイムゾーンに左右されない
// entrance: menuFooterText fillMenu
import AppKit
import Foundation
import Testing

@testable import CamBar

private func at(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
    Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

private func usage(fetchedAt: Date) throws -> Usage {
    try JSONDecoder().decode(Usage.self, from: JSONSerialization.data(withJSONObject: ["fetched_at": fetchedAt.timeIntervalSince1970, "accounts": [Any]()]))
}

private func others(fetchedAt: Date) throws -> Others {
    try JSONDecoder().decode(Others.self, from: JSONSerialization.data(withJSONObject: ["fetched_at": fetchedAt.timeIntervalSince1970, "products": [Any]()]))
}

@Test func menuFooterShowsBothTimes() throws {
    let now = at(20, 3, 0)
    let u = try usage(fetchedAt: at(20, 2, 50))
    let o = try others(fetchedAt: at(20, 2, 57))
    let footer = { (usage: Usage?, loading: Bool, others: Others?, othersLoading: Bool) in
        menuFooterText(usage: usage, loading: loading, others: others, othersLoading: othersLoading, now: now)
    }

    #expect(footer(u, false, o, false) == "更新: 2:50　そのほか: 2:57")
    #expect(footer(u, true, o, false) == "更新中…　そのほか: 2:57")
    #expect(footer(u, false, o, true) == "更新: 2:50　そのほか: 取得中…")
    #expect(footer(u, false, nil, false) == "更新: 2:50　そのほか: 未取得")
    #expect(footer(nil, false, nil, false) == "未取得　そのほか: 未取得")
    #expect(footer(try usage(fetchedAt: at(19, 23, 5)), false, o, false) == "更新: 12/19 23:05　そのほか: 2:57")
}

@MainActor
@Test func menuFooterSitsAboveReload() {
    let menu = NSMenu()
    let content = NSView()
    fillMenu(menu, content: content, footer: "更新: 2:50　そのほか: 2:57", reload: #selector(NSObject.copy), target: nil)
    let items = menu.items
    #expect(items.count == 5)
    #expect(items[0].view === content)
    #expect(items[1].isSeparatorItem)
    #expect(items[2].title == "更新: 2:50　そのほか: 2:57" && !items[2].isEnabled)
    #expect(items[3].title == "今すぐ更新" && items[3].action == #selector(NSObject.copy))
    #expect(items[4].title == "終了")
}
