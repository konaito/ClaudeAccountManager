// P19（6b3043b、#21）: 判定できない（choice unknown）ときも、全部上限のときと同じく、メニューバーに「なし」と出した。
// 性質: best が無く choice が unknown なら、メニューバーのタイトルは「不明」で「なし」ではない。
// 直す前の版には menuTitle が無い（タイトルは AppDelegate.updateTitle の中で、メニューバーの項目に直接書いていた）。
// AppDelegate はメニューバーに項目を作るので試験から作らない。直す前の版は入口が無いものとして ENTRANCE_MISSING になる。
// entrance: menuTitle
import PropertyBased
import Testing

@testable import CamBar

let unknownGen = zip(scenarioGen, Gen.letterOrNumber.string(of: 1...10).optional(valueRate: 0.3)).map { s, error in
    var s = s
    s.best = nil
    s.choice = "unknown"
    return (s, error)
}

@MainActor
@Test func unknownTitleIsNotNone() async {
    await propertyCheck(count: 100, input: unknownGen) { input in
        let (s, error) = input
        let title = menuTitle(try s.usage(), error: error)
        #expect(title.trimmingCharacters(in: .whitespaces) != "なし", "unknown のタイトルが「なし」: \(s)")
        #expect(title.trimmingCharacters(in: .whitespaces) == "不明", "unknown のタイトルが「\(title)」: \(s)")
    }
}
