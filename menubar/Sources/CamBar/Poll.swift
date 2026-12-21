// cam を走らせる側。使用率の読み取りと、期限切れのトークンの更新（issue #32）。
// 更新そのものは `cam usage --json --refresh` に任せる。CamBar が決めるのは、いま更新を走らせてよいかだけ。
import AppKit
import CoreGraphics

// LaunchAgent の標準エラー（~/Library/Logs/cam-menubar.err.log）に、時刻を付けて1行残す
func logLine(_ text: String) {
    reopenLogIfUnlinked()
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    FileHandle.standardError.write("\(f.string(from: Date())) \(text)\n".data(using: .utf8)!)
}

// ~/Library/Logs を掃除するアプリがログを消すと、launchd が開いた標準エラーはリンク数0のファイルを指したままになり、
// 書いた行を誰も読めない（2026-12-17、3日動いていた CamBar の fd 2 がリンク数0だった。issue #94）。
// 標準エラーがリンク数0の通常のファイルのときだけ、install.sh の StandardErrorPath と同じ場所に開き直す。
func reopenLogIfUnlinked() {
    var st = stat()
    guard fstat(STDERR_FILENO, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_nlink == 0 else { return }
    let home = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
    let fd = open(home + "/Library/Logs/cam-menubar.err.log", O_WRONLY | O_APPEND | O_CREAT, 0o644)
    guard fd >= 0 else { return }
    dup2(fd, STDERR_FILENO)
    close(fd)
}

// 画面の状態。更新（claude -p /usage）を走らせてよいのは、画面がついているときだけにする。
// 夜の DarkWake（2〜45秒でスリープに戻る）の間に走らせると、更新を送ったまま保存の前に止まり、
// 次の更新でそのアカウントがログアウトする恐れがある。
// DarkWake を直接知る公開の API は無い（Apple の DTS の回答 https://developer.apple.com/forums/thread/770517）ので、
// 次の2つを両方満たすときだけ「ついている」とする。
//   lit > 0        オンラインの画面に、CGDisplayIsActive が真で CGDisplayIsAsleep が偽のものがある
//   !systemAsleep  NSWorkspace の willSleepNotification の後に、didWakeNotification が来ている
// どちらかを満たさなければ更新を飛ばす。読み取りは画面が消えていても続ける。
// 起きた通知から PowerWatch.settle 秒たつまで（waking）も更新を飛ばす（#34）。
struct DisplayState {
    let online: Int
    let lit: Int
    let systemAsleep: Bool
    var waking = false

    var awake: Bool { skipReason == nil }

    // 更新を走らせない理由。走らせてよければ nil
    var skipReason: String? {
        if lit == 0 { return "画面が消えている" }
        if systemAsleep { return "スリープに入った後で、起きた通知がまだ来ていない" }
        if waking { return "起きた通知から \(Int(PowerWatch.settle)) 秒たっていない" }
        return nil
    }

    // ログへ残す生の値。更新を飛ばした行にも、更新を試した行にも添える
    var text: String {
        let power = systemAsleep ? "あり（起きた通知はまだ）" : waking ? "なし（起きた通知から \(Int(PowerWatch.settle)) 秒たっていない）" : "なし"
        return "ついている画面 \(lit) 枚、オンラインの画面 \(online) 枚、スリープの通知 \(power)"
    }

    // 画面の一覧を取れないときは、ついていないものとして扱う
    static func current(systemAsleep: Bool, waking: Bool) -> DisplayState {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var n: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &n) == .success else {
            return DisplayState(online: 0, lit: 0, systemAsleep: systemAsleep, waking: waking)
        }
        let lit = ids.prefix(Int(n)).filter { CGDisplayIsActive($0) != 0 && CGDisplayIsAsleep($0) == 0 }.count
        return DisplayState(online: Int(n), lit: lit, systemAsleep: systemAsleep, waking: waking)
    }
}

// スリープに入る通知と、起きた通知を見る。上の DTS の回答では、didWakeNotification は完全に起きたときの通知で、
// DarkWake は起きたうちに数えない（この機械の DarkWake では確かめていない）。
// 登録先は NSWorkspace.shared.notificationCenter（NotificationCenter.default には届かない）。
// 起きた通知を取りこぼすと asleep が true のまま残り、CamBar を起動し直すまで更新を走らせない。
// 通知を受けた時刻はログに残すので、pmset -g log と突き合わせられる。
//
// 起きた直後（#34）: 起きた通知の後は、次のタイマー（5分おき）まで読み取りが走らず、期限切れのコマンドの「不明」が
// 残っていた（2026-12-03〜12-08 の実ログで、起きた通知から最初の更新まで 25〜134 秒）。
// そこで、起きた通知から settle 秒は更新を走らせず（waking）、settle 秒たったら onSettled で読み取りを1回走らせる。
// その間にスリープに入る通知か次の起きた通知が来たら、その回の onSettled は呼ばない（世代で見分ける）。
// 通知センターと予約は差し替えられる（試験は tests/property/cambar の wakeSettleRunsOnePoll）。
final class PowerWatch {
    // 起きた通知から、更新を走らせてよいとするまでの秒数。2026-12-02〜12-08 の pmset -g log と
    // WirelessRadioManagerd のログで、Wake から Wi-Fi がつながるまで 0.45〜1.83 秒（行の見つかった22回）、
    // Wake から起きた通知まで 0〜3 秒（28回、秒の単位）だった。起きた通知の時点で Wi-Fi はほぼつながっている。
    // DHCP と DNS まで通るかは1回しか見ていない（12-09、Wi-Fi が切れていない回）ので、測った最大の約5倍にした。
    // 短すぎると更新が失敗して cam の10分の制限に入り、長すぎても「不明」が数秒長く残るだけなので、長い側に倒す。
    static let settle: TimeInterval = 10

    private(set) var asleep = false
    // 起きた通知から settle 秒たっていない
    private(set) var waking = false
    // 起きた通知から settle 秒たったときに呼ぶ。呼ぶのは schedule が呼ぶスレッド（既定は main）
    var onSettled: (() -> Void)?
    private var generation = 0
    private let schedule: (TimeInterval, @escaping () -> Void) -> Void
    private var observers: [NSObjectProtocol] = []

    init(center: NotificationCenter = NSWorkspace.shared.notificationCenter,
         schedule: @escaping (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
             DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
         }) {
        self.schedule = schedule
        observers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.willSleep()
        })
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.didWake()
        })
    }

    private func willSleep() {
        generation += 1
        asleep = true
        waking = false
        logLine("スリープに入る通知を受けた。起きた通知が来るまで、トークンの更新は走らせない")
    }

    private func didWake() {
        generation += 1
        let mine = generation
        asleep = false
        waking = true
        logLine("起きた通知を受けた。\(Int(PowerWatch.settle)) 秒たったら読み取りを1回走らせる")
        schedule(PowerWatch.settle) { [weak self] in
            guard let self, self.generation == mine else { return }
            self.waking = false
            self.onSettled?()
        }
    }
}

// 更新の間だけアイドルスリープを止める（pmset -g assertions の PreventUserIdleSystemSleep）。
// 蓋を閉じたときなどのスリープは止まらず、DarkWake の間は働かない（IOPMLib.h）。画面の判定の代わりにはならない。
// claude は外から止めない決まりなので、終わらないときに備え、上限を過ぎたらスリープ止めだけを外す。
final class SleepHold {
    // 上限（秒）。CamBar が読みに行く間隔と同じにしてある
    static let limit: TimeInterval = 300
    private let lock = NSLock()
    private var token: NSObjectProtocol?

    init(reason: String) {
        token = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled, reason: reason)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + SleepHold.limit) { [weak self] in
            if self?.end() == true {
                logLine("トークンの更新が \(Int(SleepHold.limit)) 秒たっても終わらないので、スリープ止めだけを外した（claude は止めていない）")
            }
        }
    }

    // 外したら true。もう外してあれば false
    @discardableResult
    func end() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let token else { return false }
        ProcessInfo.processInfo.endActivity(token)
        self.token = nil
        return true
    }
}

// 別のスレッドで読んだ標準エラーを受け取る入れ物
final class DataBox: @unchecked Sendable {
    var data = Data()
}

enum Cam {
    // 試すときは CAM_BIN で別の cam を指せる
    static let path = ProcessInfo.processInfo.environment["CAM_BIN"] ?? NSHomeDirectory() + "/.cam/bin/cam"

    // cam に渡す PATH。launchd から起動した CamBar の PATH は /usr/bin:/bin:/usr/sbin:/sbin で、
    // cam が使う jq（Homebrew のとき）も、更新で走らせる claude（~/.local/bin）も入っていない。
    // cam は環境変数の HOME を見るので、ここも HOME を先に使う
    static var searchPath: String {
        let home = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
        return "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    }

    // たまった標準出力の先頭から、JSON 1件ぶんを取り出す。まだ1件に足りなければ nil を返す。
    // cam usage --json --refresh は1行に1件ずつ出す。cam usage --json と、--refresh を知らない前の版の cam は、
    // 複数行に整形した1件を出す。どちらも読めるよう、改行のたびに、先頭からそこまでが1件として読めるかを試す
    static func takeUsage(_ buf: inout Data) -> Usage? {
        var from = buf.startIndex
        while let newline = buf[from...].firstIndex(of: 0x0A) {
            if let usage = try? JSONDecoder().decode(Usage.self, from: Data(buf[..<newline])) {
                buf = Data(buf[buf.index(after: newline)...])
                return usage
            }
            from = buf.index(after: newline)
        }
        return nil
    }

    // cam usage --json を1回走らせ、JSON が1件届くたびに onUsage を呼ぶ（呼ぶのは、この関数を呼んだスレッド）。
    // refresh が true なら --refresh を付ける。--json は必ず先に置く（前の版の cam は1つ目の引数だけを見る）。
    // fresh が true なら、60秒以内の控えを使わせない（「今すぐ更新」。--refresh は自分で控えを飛ばす）。
    // cam が標準エラーに出した行を返す。
    @discardableResult
    static func usage(refresh: Bool, fresh: Bool = false, onUsage: (Usage) -> Void) throws -> [String] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = refresh ? ["usage", "--json", "--refresh"] : ["usage", "--json"]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = searchPath
        if fresh { env["CAM_USAGE_FRESH_SECONDS"] = "0" }
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = out
        p.standardError = err
        try p.run()
        // 標準エラーは別のスレッドで読む。更新の進み具合が出るので、標準出力を読み終わるまでためない
        let errBox = DataBox()
        let group = DispatchGroup()
        DispatchQueue.global(qos: .utility).async(group: group) {
            errBox.data = err.fileHandleForReading.readDataToEndOfFile()
        }
        var buf = Data()
        var count = 0
        while true {
            let chunk = out.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            buf.append(chunk)
            while let usage = takeUsage(&buf) {
                onUsage(usage)
                count += 1
            }
        }
        p.waitUntilExit()
        group.wait()
        let errText = String(data: errBox.data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard p.terminationStatus == 0 else {
            throw NSError(domain: "cam", code: Int(p.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: errText.isEmpty ? "cam usage が失敗した（終了コード \(p.terminationStatus)）" : errText])
        }
        // 改行で終わらない最後の1件
        if buf.contains(where: { !$0.isASCIIWhitespace }) {
            onUsage(try JSONDecoder().decode(Usage.self, from: buf))
            count += 1
        }
        guard count > 0 else {
            throw NSError(domain: "cam", code: 0, userInfo: [NSLocalizedDescriptionKey: "cam usage が何も出さなかった"])
        }
        return errText.split(separator: "\n").map(String.init)
    }

    // 1回ぶんの読み取り。画面がついていて allowRefresh なら --refresh を付け、期限切れの対象を cam に更新させる。
    // 画面が消えていれば読むだけにし、対象（refresh_targets）があれば、飛ばしたことを1行残す。
    // 更新が始まるとき（refreshing の入った1件目が届いたとき）から cam が終わるまで、アイドルスリープを止める。
    // そのときに「更新を試す」と残し、cam が標準エラーに出した結果は、終わった後に残す。
    // cam は refreshing を出した後で、10分以内に試した・claude が動いているなどの理由で飛ばすことがある。
    // そのコマンドは、条件が変わるまで5分ごとに「更新を試す」と「飛ばした」の2行が残る。
    static func poll(display: DisplayState, allowRefresh: Bool, fresh: Bool = false, onUsage: (Usage) -> Void) throws {
        let refresh = display.awake && allowRefresh
        var hold: SleepHold?
        defer { hold?.end() }
        let lines = try usage(refresh: refresh, fresh: fresh) { usage in
            let targets = usage.refresh_targets ?? []
            let refreshing = usage.refreshing ?? []
            if refresh, !refreshing.isEmpty, hold == nil {
                let names = refreshing.joined(separator: " ")
                // 理由は pmset -g assertions に出る。日本語だと空（named: ""）で出るので、英字で書く
                hold = SleepHold(reason: "CamBar: refreshing expired tokens (\(names))")
                logLine("期限切れのトークンの更新を試す（対象: \(names)。\(display.text)）")
            }
            if let reason = display.skipReason, !targets.isEmpty {
                logLine("\(reason)ので、期限切れのトークンの更新を飛ばした（対象: \(targets.joined(separator: " "))。\(display.text)）")
            }
            onUsage(usage)
        }
        lines.forEach { logLine($0) }
    }
}

private extension UInt8 {
    var isASCIIWhitespace: Bool { self == 0x20 || self == 0x0A || self == 0x0D || self == 0x09 }
}

// 確かめ用。CamBar --poll --display on|off|asleep|waking [--fresh]
// --fresh は「今すぐ更新」と同じく、cam に60秒以内の控えを使わせない。
// メニューバーに何も出さず、アプリと同じ1回ぶんの読み取り（Cam.poll）を走らせ、届いた JSON を1件1行の要約で
// 標準出力に出して終わる。ログは標準エラーに出る。画面の状態は引数で決め、本物の画面は見ない。
//   on: 画面がついている   off: ついている画面が無い   asleep: 画面はついているが、スリープの通知の後
//   waking: 画面はついていて起きた通知も来たが、そこから PowerWatch.settle 秒たっていない
// 一時 HOME と CAM_TEST_* で差し替えた試験からだけ使う。走らせ方は tests/cambar_poll_test.sh にある。
// CAM_BIN と CAM_TEST_KEYCHAIN が無ければ断る。CAM_BIN が無いと本物の ~/.cam/bin/cam を呼び、
// CAM_TEST_KEYCHAIN が無いと cam が本物の Keychain を読んで、本物のアカウントの更新を走らせるため。
func pollPreview(_ args: [String]) -> Never {
    func fail(_ text: String) -> Never {
        FileHandle.standardError.write((text + "\n").data(using: .utf8)!)
        exit(2)
    }
    let env = ProcessInfo.processInfo.environment
    guard env["CAM_BIN"] != nil, env["CAM_TEST_KEYCHAIN"] != nil else {
        fail("CAM_BIN と CAM_TEST_KEYCHAIN が要る。--poll は試験用で、本物の cam と Keychain では走らせない")
    }
    guard (args.count == 2 || (args.count == 3 && args[2] == "--fresh")), args[0] == "--display" else {
        fail("使い方: CAM_BIN=<cam> CamBar --poll --display on|off|asleep|waking [--fresh]")
    }
    let fresh = args.count == 3
    let display: DisplayState
    switch args[1] {
    case "on": display = DisplayState(online: 1, lit: 1, systemAsleep: false)
    case "off": display = DisplayState(online: 1, lit: 0, systemAsleep: false)
    case "asleep": display = DisplayState(online: 1, lit: 1, systemAsleep: true)
    case "waking": display = DisplayState(online: 1, lit: 1, systemAsleep: false, waking: true)
    default: fail("使い方: CAM_BIN=<cam> CamBar --poll --display on|off|asleep|waking [--fresh]")
    }
    do {
        try Cam.poll(display: display, allowRefresh: true, fresh: fresh) { usage in
            let accounts = usage.accounts.map { a in
                "\(a.name):\(a.status ?? "?"):\(a.five_hour.map { String(Int($0)) } ?? "-")"
            }
            print("usage best=\(usage.best ?? "-")"
                + " refreshing=\((usage.refreshing ?? []).joined(separator: ","))"
                + " targets=\((usage.refresh_targets ?? []).joined(separator: ","))"
                + " accounts=\(accounts.joined(separator: ","))")
        }
        exit(0)
    } catch {
        FileHandle.standardError.write("\(error.localizedDescription)\n".data(using: .utf8)!)
        exit(1)
    }
}
