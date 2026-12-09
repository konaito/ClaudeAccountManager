// #34: 起きた通知の後は、次のタイマー（5分おき）まで読み取りが走らず、期限切れのコマンドの「不明」が残っていた。
// 性質: 起きた通知から PowerWatch.settle 秒は更新を走らせない（DisplayState が飛ばす理由を返す）。
// settle 秒たったら onSettled を1回だけ呼ぶ。その間にスリープに入る通知か次の起きた通知が来ていれば、その回は呼ばない。
// 通知センターは NotificationCenter() の新しいもの、予約（settle 秒後に呼ぶ）は試験が持つ偽物にして、
// スリープ・起きた・予約の発火を任意の順に並べる。本物の画面・スリープ・時計は使わない。
// entrance: PowerWatch
import AppKit
import PropertyBased
import Testing

@testable import CamBar

enum PowerEvent: Sendable, CustomStringConvertible {
    case sleep
    case wake
    // まだ呼んでいない予約のうち、k 番目（個数で割った余り）を呼ぶ。無ければ何もしない
    case fire(Int)

    var description: String {
        switch self {
        case .sleep: "sleep"
        case .wake: "wake"
        case .fire(let k): "fire(\(k))"
        }
    }
}

let powerEventGen = zip(Gen.int(in: 0...2), Gen.int(in: 0...7)).map { kind, k -> PowerEvent in
    switch kind {
    case 0: .sleep
    case 1: .wake
    default: .fire(k)
    }
}

@MainActor
final class FakeSchedule {
    // 予約。wakeIndex はその予約を作った起きた通知の番号
    var pending: [(wakeIndex: Int, delay: TimeInterval, work: () -> Void)] = []
    var nextWake = 0
}

@MainActor
@Test func wakeSettleRunsOnePoll() async {
    await propertyCheck(count: 200, input: powerEventGen.array(of: 0...12)) { events in
        let center = NotificationCenter()
        let fake = FakeSchedule()
        let watch = PowerWatch(center: center) { delay, work in
            MainActor.assumeIsolated {
                fake.pending.append((wakeIndex: fake.nextWake, delay: delay, work: work))
            }
        }
        var settled = 0
        watch.onSettled = { settled += 1 }

        // 期待する状態（模型）
        var lastPower: PowerEvent?
        var lastWake = -1
        var lastWakeFired = false
        var expectedSettled = 0

        for e in events {
            switch e {
            case .sleep:
                center.post(name: NSWorkspace.willSleepNotification, object: nil)
                lastPower = .sleep
            case .wake:
                fake.nextWake += 1
                lastWake = fake.nextWake
                lastWakeFired = false
                center.post(name: NSWorkspace.didWakeNotification, object: nil)
                lastPower = .wake
                #expect(fake.pending.last?.wakeIndex == lastWake, "起きた通知で予約していない: \(events)")
                #expect(fake.pending.last?.delay == PowerWatch.settle, "予約の秒数が settle でない: \(events)")
            case .fire(let k):
                guard !fake.pending.isEmpty else { continue }
                let p = fake.pending.remove(at: k % fake.pending.count)
                // 最後の電源の通知がこの予約を作った起きた通知なら、読み取りを1回走らせる
                if case .wake = lastPower, p.wakeIndex == lastWake {
                    expectedSettled += 1
                    lastWakeFired = true
                }
                p.work()
            }
            let asleep: Bool
            let waking: Bool
            switch lastPower {
            case .sleep: asleep = true; waking = false
            case .wake: asleep = false; waking = !lastWakeFired
            default: asleep = false; waking = false
            }
            #expect(watch.asleep == asleep, "asleep が \(watch.asleep)（期待 \(asleep)）: \(events)")
            #expect(watch.waking == waking, "waking が \(watch.waking)（期待 \(waking)）: \(events)")
            #expect(settled == expectedSettled, "onSettled が \(settled) 回（期待 \(expectedSettled) 回）: \(events)")
            // 画面がついていても、スリープの通知の後か、起きた通知から settle 秒たっていなければ更新を走らせない
            let display = DisplayState(online: 1, lit: 1, systemAsleep: watch.asleep, waking: watch.waking)
            #expect(display.awake == (!asleep && !waking), "更新を走らせるかの判定が違う: \(display.text) \(events)")
        }
    }
}
