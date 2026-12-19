// メニューの Claude の表の下に出す、Codex・agy・Grok のプランの使用枠（issue #105）。
// 値は `cam others --json` だけから取る。メニューバーのタイトルと Claude の表には使わない。
import AppKit
import SwiftUI

struct OtherWindow: Decodable {
    let id: String?
    let name: String?
    let used_percent: Double?
    let resets_at: Double?
    let reset_passed: Bool?
}

struct OtherGroup: Decodable {
    let id: String?
    let name: String?
    let windows: [OtherWindow]?
}

struct OtherProduct: Decodable, Identifiable {
    let id: String
    let name: String
    // ok・cached（取れず、控えを出している）・unknown
    let status: String?
    let reason: String?
    let as_of: Double?
    let plan: String?
    let groups: [OtherGroup]?
    let reset_credits: Double?
    let raw: String?
}

struct Others: Decodable {
    let fetched_at: Double
    let products: [OtherProduct]
}

let othersTimeZone = TimeZone(identifier: "Asia/Tokyo")!

func othersClock(_ epoch: Double, now: Date) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = othersTimeZone
    let date = Date(timeIntervalSince1970: epoch)
    let f = DateFormatter()
    f.locale = Locale(identifier: "ja_JP")
    f.timeZone = othersTimeZone
    f.dateFormat = calendar.isDate(date, inSameDayAs: now) ? "H:mm" : "M/d H:mm"
    return f.string(from: date)
}

// cam others が控えに付ける印に加え、CamBar が前回の値を出し続けている間にリセット時刻を過ぎた枠も、同じ扱いにする
func othersResetPassed(_ w: OtherWindow, now: Date) -> Bool {
    w.reset_passed == true || (w.resets_at.map { $0 <= now.timeIntervalSince1970 } ?? false)
}

func othersUsed(_ w: OtherWindow, now: Date) -> Double? {
    othersResetPassed(w, now: now) ? 0 : w.used_percent
}

func othersResetText(_ w: OtherWindow, now: Date) -> String {
    if othersResetPassed(w, now: now) { return "リセット時刻を過ぎた控え" }
    guard let at = w.resets_at else { return "" }
    return othersClock(at, now: now) + " リセット"
}

func othersPercent(_ v: Double?) -> String {
    v == nil ? "不明" : percent(v)
}

struct OthersView: View {
    let others: Others?
    let error: String?
    var loading = false
    var now = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("そのほか")
                Spacer(minLength: 14)
                Text(fetchedText)
            }
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
            if let others {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                    ForEach(others.products) { p in
                        product(p)
                    }
                }
            }
            if let error {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 360, alignment: .leading)
            }
            if others == nil && error == nil {
                Text("読み込み中…").foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    var fetchedText: String {
        if loading { return "取得中…" }
        guard let others else { return "" }
        return "取得 " + othersClock(others.fetched_at, now: now)
    }

    @ViewBuilder
    func product(_ p: OtherProduct) -> some View {
        let groups = p.groups ?? []
        GridRow {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(p.name).font(.system(size: 13))
                if let plan = p.plan {
                    Text(plan).font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            .gridCellColumns(3)
        }
        if p.status == "unknown" {
            note(Text("不明").font(.system(size: 13)) + Text("  " + (p.reason ?? "取れなかった")).font(.system(size: 10)), tint: .secondary)
        } else if p.status == "cached" {
            let asOf = p.as_of.map { othersClock($0, now: now) + " 時点の値" } ?? "控えの値"
            note(Text(asOf).foregroundColor(.orange) + Text(p.reason.map { "・" + $0 } ?? ""), tint: .secondary)
        }
        ForEach(Array(groups.enumerated()), id: \.offset) { _, g in
            if groups.count > 1 || g.name != nil {
                GridRow {
                    Text(g.name ?? g.id ?? "")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 10)
                        .gridCellColumns(3)
                }
            }
            ForEach(Array((g.windows ?? []).enumerated()), id: \.offset) { _, w in
                let used = othersUsed(w, now: now)
                GridRow {
                    Text(w.name ?? w.id ?? "?").padding(.leading, 10)
                    Text(othersPercent(used))
                        .foregroundStyle(used == nil ? Color.secondary : color(used))
                        .gridColumnAlignment(.trailing)
                    Text(othersResetText(w, now: now))
                        .font(.system(size: 10))
                        .foregroundStyle(othersResetPassed(w, now: now) ? Color.orange : Color.secondary)
                }
                .font(.system(size: 13).monospacedDigit())
                .fixedSize()
            }
        }
        if let n = p.reset_credits, n > 0 {
            note(Text("リセット残り \(Int(n))"), tint: .secondary)
        }
        if let raw = p.raw {
            GridRow {
                VStack(alignment: .leading, spacing: 2) {
                    Text("未解釈の JSON").font(.system(size: 10)).foregroundStyle(.secondary)
                    Text(raw)
                        .font(.system(size: 10, design: .monospaced))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 360, alignment: .leading)
                }
                .padding(.leading, 10)
                .gridCellColumns(3)
            }
        }
    }

    // 3列にまたがる行。長い理由で Grid の列を広げないよう、幅 360 で折り返す
    func note(_ text: Text, tint: Color) -> some View {
        GridRow {
            text
                .font(.system(size: 10))
                .foregroundStyle(tint)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 360, alignment: .leading)
                .padding(.leading, 10)
                .gridCellColumns(3)
        }
    }
}

// Claude の表と、その下のそのほか。メニューの1項目に入れる
struct MenuContent: View {
    let usage: Usage?
    let error: String?
    let others: Others?
    let othersError: String?
    var othersLoading = false
    var now = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            UsageView(usage: usage, error: error, now: now)
            Divider().padding(.horizontal, 14)
            OthersView(others: others, error: othersError, loading: othersLoading, now: now)
        }
    }
}

// 時間切れの印。取得のスレッドと止める側のスレッドから触る
private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.lock(); value = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

extension Cam {
    // cam others は製品ごとに15秒で打ち切る。cam 自体が終わらないときのために、外側でも止める
    static let othersTimeout: TimeInterval = 20

    static func others(fresh: Bool, timeout: TimeInterval = othersTimeout) throws -> Others {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = fresh ? ["others", "--json", "--fresh"] : ["others", "--json"]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = searchPath
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = out
        p.standardError = err
        try p.run()
        let timedOut = Flag()
        let stop = DispatchWorkItem {
            if p.isRunning {
                timedOut.set()
                p.terminate()
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: stop)
        let errBox = DataBox()
        let group = DispatchGroup()
        DispatchQueue.global(qos: .utility).async(group: group) {
            errBox.data = err.fileHandleForReading.readDataToEndOfFile()
        }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        stop.cancel()
        group.wait()
        if timedOut.isSet {
            throw NSError(domain: "cam", code: 124, userInfo: [NSLocalizedDescriptionKey: "そのほかの取得が \(Int(timeout)) 秒で終わらなかった"])
        }
        let errText = String(data: errBox.data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard p.terminationStatus == 0 else {
            throw NSError(domain: "cam", code: Int(p.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: errText.isEmpty ? "cam others が失敗した（終了コード \(p.terminationStatus)）" : errText])
        }
        do {
            return try JSONDecoder().decode(Others.self, from: data)
        } catch {
            // cam others の無い前の版の cam は、知らないコマンドに使い方を出して 0 で終わる
            throw NSError(domain: "cam", code: 0, userInfo: [NSLocalizedDescriptionKey: "cam others の出力を読めなかった（cam が前の版かもしれない）"])
        }
    }
}

// 確かめ用。CamBar --others [--fresh] [--timeout <秒>]
// メニューバーに何も出さず、アプリと同じ1回ぶんの cam others を走らせ、製品ごとに1行の要約を標準出力に出して終わる。
// 取れなかったときは理由を標準エラーに出し、終了コード 1 で終わる。
// 本物の codex・agy・grok を呼ばないよう、CAM_BIN が無ければ断る。走らせ方は tests/cambar_others_test.sh にある。
func othersPreview(_ args: [String]) -> Never {
    func fail(_ text: String) -> Never {
        FileHandle.standardError.write((text + "\n").data(using: .utf8)!)
        exit(2)
    }
    guard ProcessInfo.processInfo.environment["CAM_BIN"] != nil else {
        fail("CAM_BIN が要る。--others は試験用で、本物の cam では走らせない")
    }
    var fresh = false
    var timeout = Cam.othersTimeout
    var rest = args[...]
    while let a = rest.popFirst() {
        switch a {
        case "--fresh": fresh = true
        case "--timeout":
            guard let v = rest.popFirst().flatMap(Double.init), v > 0 else { fail("使い方: CAM_BIN=<cam> CamBar --others [--fresh] [--timeout <秒>]") }
            timeout = v
        default: fail("使い方: CAM_BIN=<cam> CamBar --others [--fresh] [--timeout <秒>]")
        }
    }
    do {
        let o = try Cam.others(fresh: fresh, timeout: timeout)
        for p in o.products {
            let windows = (p.groups ?? []).flatMap { $0.windows ?? [] }.map { w in
                "\(w.name ?? "?"):\(w.used_percent.map { String(Int($0.rounded())) } ?? "-")"
            }
            print("\(p.id) status=\(p.status ?? "-") windows=\(windows.joined(separator: ",")) reason=\(p.reason ?? "-")")
        }
        exit(0)
    } catch {
        FileHandle.standardError.write("\(error.localizedDescription)\n".data(using: .utf8)!)
        exit(1)
    }
}
