// CamBar: cam のコマンドごとの使用率をメニューバーに出す。
// 使用率は `cam usage --json` の結果だけを使い、取得の仕組みは cam 側に1本化する。
// 画面がついている間は `--refresh` を付け、トークンの期限切れで値の分からないコマンドを cam に更新させる（Poll.swift）。
// アカウントの切り替えはしない（起動は端末で cam auto か各コマンドを使う）。
import AppKit
import SwiftUI

struct Account: Decodable, Identifiable {
    let name: String
    let email: String
    // ok・cached（API から取れず、前回取れた控えの値を出している）・limited・notoken・error。古い cam には無い
    let status: String?
    // 使用率が取れない理由。ok と cached では null だが、トークンの期限切れの控え（cached）には入る
    let reason: String?
    let as_of: Double?
    let five_hour: Double?
    let seven_day: Double?
    let five_hour_resets_at: Double?
    let seven_day_resets_at: Double?
    // setup-token か login。古い cam には無い
    let auth: String?
    let token_expires_at: Double?
    var id: String { name }
}

// cam の SETUP_TOKEN_WARN_DAYS と同じ値。JSON には入らないので、cam の値を変えたらここも変える
let setupTokenWarnSeconds: Double = 30 * 86400

func setupTokenText(_ a: Account, now: Date) -> (String, Color)? {
    guard a.auth == "setup-token" else { return nil }
    guard let exp = a.token_expires_at else { return ("setup-token", .secondary) }
    let f = DateFormatter()
    f.dateFormat = "yyyy/M/d"
    let left = exp - now.timeIntervalSince1970
    if left <= 0 { return ("setup-token の期限切れ（\(f.string(from: Date(timeIntervalSince1970: exp))) ごろ）", .red) }
    if left <= setupTokenWarnSeconds { return ("setup-token の期限が近い（\(f.string(from: Date(timeIntervalSince1970: exp))) ごろ）", .orange) }
    return ("setup-token・\(f.string(from: Date(timeIntervalSince1970: exp))) ごろまで", .secondary)
}

struct Usage: Decodable {
    let best: String?
    // cam auto の選び方。normal・fallback・none（値の分かる全コマンドが上限）・unknown（判定できない）。古い cam には無い
    let choice: String?
    // トークンの期限切れで値の分からないコマンド。cam usage --json --refresh が更新する対象。古い cam には無い
    let refresh_targets: [String]?
    // いま cam が更新しているコマンド。--refresh の1件目にだけ入る。更新の cam が終わるまで、アプリがこの値を保つ
    var refreshing: [String]?
    let fetched_at: Double
    let accounts: [Account]
}

func percent(_ v: Double?) -> String {
    guard let v else { return "?" }
    return "\(Int(v.rounded()))%"
}

func color(_ v: Double?) -> Color {
    guard let v else { return .secondary }
    if v >= 100 { return .red }
    if v >= 80 { return .orange }
    return .primary
}

// 控えの値を取った時刻。前日以前なら日付も付ける
func asOfText(_ epoch: Double, now: Date) -> String {
    let date = Date(timeIntervalSince1970: epoch)
    let f = DateFormatter()
    f.dateFormat = Calendar.current.isDate(date, inSameDayAs: now) ? "H:mm" : "M/d H:mm"
    return f.string(from: date)
}

// cam の STALE_SECONDS と同じ値。これより前に取った控えは、cam auto が使用率の分からないコマンドとして扱う。
// JSON には入らないので、cam の値を変えたらここも変える
let staleSeconds: Double = 18000

// 5時間より前に取った控え。5時間枠はその後にリセットされているので、値は分からない。
// 基準は cam が best を決めた時刻（fetched_at）にし、メニューを開いた時刻にはしない
func isStale(_ a: Account, fetchedAt: Double) -> Bool {
    guard a.status == "cached", let asOf = a.as_of else { return false }
    return fetchedAt - asOf > staleSeconds
}

// 更新中のコマンドの、理由の欄に出す文
let refreshingText = "トークンを更新中…"

func resetText(_ epoch: Double?, _ format: String) -> String {
    guard let epoch else { return "" }
    let f = DateFormatter()
    f.locale = Locale(identifier: "ja_JP")
    f.dateFormat = format
    return f.string(from: Date(timeIntervalSince1970: epoch)) + " リセット"
}

struct UsageView: View {
    let usage: Usage?
    let error: String?
    var now = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let usage {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                    GridRow {
                        Text("")
                        Text("5時間").gridColumnAlignment(.trailing)
                        Text("")
                        Text("週次").gridColumnAlignment(.trailing)
                        Text("")
                    }
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    ForEach(usage.accounts) { a in
                        // 更新中のコマンドは、理由の代わりに更新中だと出す
                        let refreshing = usage.refreshing?.contains(a.name) == true
                        row(a, best: a.name == usage.best, stale: isStale(a, fetchedAt: usage.fetched_at), refreshing: refreshing)
                        // 控えの値の理由（トークンの期限切れなど）は、名前の列を広げないよう行の下に全幅で出す
                        if a.status == "cached", a.five_hour != nil, let reason = a.reason {
                            GridRow {
                                Text(refreshing ? refreshingText : reason)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .gridCellColumns(5)
                            }
                        }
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
            if usage == nil && error == nil {
                Text("読み込み中…").foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    func row(_ a: Account, best: Bool, stale: Bool, refreshing: Bool) -> some View {
        GridRow {
            VStack(alignment: .leading, spacing: 1) {
                // cam auto が選ぶコマンドには * を付ける
                Text(best ? "*\(a.name)" : a.name).font(.system(size: 13))
                Text(a.email).font(.system(size: 10)).foregroundStyle(.secondary)
                if let (text, tint) = setupTokenText(a, now: now) {
                    Text(text).font(.system(size: 10)).foregroundStyle(tint)
                }
                if a.status == "cached", let asOf = a.as_of {
                    Text(asOfText(asOf, now: now) + " 時点の値").font(.system(size: 10)).foregroundStyle(.orange)
                } else if a.status == "ok", a.auth == "setup-token", let asOf = a.as_of {
                    // statusline で見た値に1を足したもの（issue #95）。観測の後に使った分は入らないので、見た時刻を出す
                    Text(asOfText(asOf, now: now) + " に statusline で見た値").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            if a.five_hour == nil {
                Text("不明").foregroundStyle(.secondary)
                if refreshing {
                    // 短い文なので、5時間枠のリセットの列だけに置く。3列にまたがせると、Grid が名前と週次の列を縮める
                    Text(refreshingText).font(.system(size: 10)).foregroundStyle(.secondary)
                } else {
                    Text(a.reason ?? "一度 \(a.name) を起動すると直る").font(.system(size: 10)).foregroundStyle(.secondary)
                        .gridCellColumns(3)
                }
            } else {
                // 古い控えの5時間枠は 0% と出さない（使えるように見えるため）。週次はリセット前なら意味があるので出す
                if stale {
                    Text("不明").foregroundStyle(.secondary)
                    Text("")
                } else {
                    Text(percent(a.five_hour)).foregroundStyle(color(a.five_hour))
                    Text(resetText(a.five_hour_resets_at, "H:mm")).font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Text(percent(a.seven_day)).foregroundStyle(color(a.seven_day))
                Text(resetText(a.seven_day_resets_at, "M/d H:mm")).font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 13).monospacedDigit())
        // どの欄も、文の幅より狭くしない。理由の文を3列にまたがせた行があると、Grid がまたいだ列の幅をその文に合わせて
        // 縮め、メールが省略され、リセットの時刻が折り返していた（#35）
        .fixedSize()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var usage: Usage?
    var error: String?
    // 読み取り中。最初の JSON が届くか、cam が終わるまで
    var loading = false
    // 読み取りの通し番号。更新の cam は1件目の後も動き続け、その間に次の読み取りが始まることがある。
    // 後から届いた前の回の JSON で、次の回の「読み取り中」を消さないために使う
    var pollCount = 0
    // --refresh を付けた cam が動いている。終わるまで次の --refresh は出さず、読むだけにする。
    // claude は外から止めないので、終わらないことがあっても表示は止めない
    var refreshRunning = false
    // 更新中のコマンド。更新の cam が終わるまで、届いた JSON の refreshing をこの値にそろえる
    var refreshingNow: [String] = []
    let power = PowerWatch()
    // 起きた後の読み取り（#34）を、動いている読み取りが終わるのを待って走らせる
    var pollAfterLoading = false
    var timer: Timer?
    // そのほかの製品（#105）。Claude の usage・error・loading とは分け、タイトルには使わない
    var others: Others?
    var othersError: String?
    var othersLoading = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let button = item.button {
            let image = NSImage(systemSymbolName: "gauge.with.dots.needle.33percent", accessibilityDescription: "cam")
            image?.isTemplate = true
            button.image = image
            button.imagePosition = .imageLeading
        }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        updateTitle()
        power.onSettled = { [weak self] in self?.refreshAfterWake() }
        refresh()
        refreshOthers(fresh: false)
        // 使用率の API は公開されていないので、間隔は控えめにする
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            self?.refresh()
            self?.refreshOthers(fresh: false)
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let now = Date()
        let host = NSHostingView(rootView: MenuContent(usage: usage, error: error, others: others, othersError: othersError, now: now))
        host.frame.size = host.fittingSize
        fillMenu(menu, content: host,
                 footer: menuFooterText(usage: usage, loading: loading, others: others, othersLoading: othersLoading, now: now),
                 reload: #selector(refreshNow), target: self)
    }

    @objc func refreshNow() {
        refresh(fresh: true)
        refreshOthers(fresh: true)
    }

    // 使用率を読む。画面がついていれば、期限切れで値の分からないコマンドを cam に更新させる。
    // 更新の対象があるとき、cam は今の値を先に出し、更新してから取り直した値をもう1件出す。
    // 1件目で表示を替えるので、更新（1コマンド数秒）の間も表示は待たせない
    func refresh(fresh: Bool = false) {
        guard !loading else { return }
        loading = true
        pollCount += 1
        let poll = pollCount
        let display = DisplayState.current(systemAsleep: power.asleep, waking: power.waking)
        let allowRefresh = !refreshRunning
        let withRefresh = display.awake && allowRefresh
        if withRefresh { refreshRunning = true }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = Result {
                try Cam.poll(display: display, allowRefresh: allowRefresh, fresh: fresh) { u in
                    DispatchQueue.main.async { self?.received(u, poll: poll, withRefresh: withRefresh) }
                }
            }
            DispatchQueue.main.async { self?.finished(result, poll: poll, withRefresh: withRefresh) }
        }
    }

    // cam others を1回走らせる。Claude の読み取りとは別に動かし、遅くても失敗してもタイトルと Claude の表に触らない。
    // 失敗したときは前回の値を残し、失敗したことだけ出す
    func refreshOthers(fresh: Bool) {
        guard !othersLoading else { return }
        othersLoading = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = Result { try Cam.others(fresh: fresh) }
            DispatchQueue.main.async { self?.receivedOthers(result) }
        }
    }

    func receivedOthers(_ result: Result<Others, Error>) {
        othersLoading = false
        switch result {
        case .success(let o):
            others = o
            othersError = nil
        case .failure(let e):
            othersError = e.localizedDescription
        }
    }

    // 起きた通知から PowerWatch.settle 秒たった（#34）。次のタイマーを待たずに読み取りを1回走らせ、
    // 期限切れのコマンドがあれば更新させる。読み取りが動いていれば、それが終わってから走らせる
    func refreshAfterWake() {
        if loading {
            pollAfterLoading = true
            logLine("起きた通知から \(Int(PowerWatch.settle)) 秒たったが、読み取りが動いているので、終わってから1回走らせる")
            return
        }
        logLine("起きた通知から \(Int(PowerWatch.settle)) 秒たったので、読み取りを1回走らせる")
        refresh()
    }

    // JSON が1件届いた
    func received(_ u: Usage, poll: Int, withRefresh: Bool) {
        if poll == pollCount { loading = false }
        if withRefresh { refreshingNow = u.refreshing ?? [] }
        var u = u
        u.refreshing = refreshingNow
        usage = u
        error = nil
        updateTitle()
    }

    // cam が終わった
    func finished(_ result: Result<Void, Error>, poll: Int, withRefresh: Bool) {
        if poll == pollCount { loading = false }
        if withRefresh {
            refreshRunning = false
            refreshingNow = []
            usage?.refreshing = []
        }
        if case .failure(let e) = result {
            // 前回の値は残し、失敗したことだけ出す
            error = e.localizedDescription
        }
        updateTitle()
        if pollAfterLoading, !loading {
            pollAfterLoading = false
            logLine("起きた後の読み取りを走らせる")
            refresh()
        }
    }

    // メニューバーには cam auto が選ぶコマンドとその5時間枠を出す
    func updateTitle() {
        item.button?.title = menuTitle(usage, error: error)
    }
}

func menuFooterText(usage: Usage?, loading: Bool, others: Others?, othersLoading: Bool, now: Date) -> String {
    let claude = loading ? "更新中…" : usage.map { "更新: " + asOfText($0.fetched_at, now: now) } ?? "未取得"
    let rest = othersLoading ? "取得中…" : others.map { asOfText($0.fetched_at, now: now) } ?? "未取得"
    return claude + "　そのほか: " + rest
}

func fillMenu(_ menu: NSMenu, content: NSView, footer: String, reload: Selector, target: AnyObject?) {
    menu.removeAllItems()
    let view = NSMenuItem()
    view.view = content
    menu.addItem(view)
    menu.addItem(.separator())
    let updated = NSMenuItem(title: footer, action: nil, keyEquivalent: "")
    updated.isEnabled = false
    menu.addItem(updated)
    let reloadItem = NSMenuItem(title: "今すぐ更新", action: reload, keyEquivalent: "r")
    reloadItem.target = target
    menu.addItem(reloadItem)
    menu.addItem(NSMenuItem(title: "終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
}

func menuTitle(_ usage: Usage?, error: String?) -> String {
    if let usage, let best = usage.best, let a = usage.accounts.first(where: { $0.name == best }) {
        return " \(best) \(percent(a.five_hour))"
    } else if usage?.choice == "unknown" {
        // 使えるコマンドが無く、使用率の分からないコマンドがある。全部上限（none）とは分ける
        return " 不明"
    } else if usage != nil {
        return " なし"
    } else {
        return error == nil ? " …" : " ?"
    }
}

// AppDelegate はメニューバーに項目を作るので、確かめ用の引数のときはその前に終わる。
// -- で始まる知らない引数ではアプリを起動しない（確かめのつもりの打ち間違いで、メニューバーに2つ目を出さないため）
let arguments = Array(CommandLine.arguments.dropFirst())
if let mode = arguments.first, mode.hasPrefix("--") {
    let rest = Array(arguments.dropFirst())
    switch mode {
    case "--render":
        MainActor.assumeIsolated { renderPreview(rest) }
    case "--poll":
        pollPreview(rest)
    case "--others":
        othersPreview(rest)
    case "--print-path":
        // cam に渡す PATH。試験が、この PATH で claude が偽物を指すことを確かめるのに使う
        print(Cam.searchPath)
        exit(0)
    case "--display-state":
        // いまの画面の判定を出す（スリープの通知は見ない）
        let display = DisplayState.current(systemAsleep: false, waking: false)
        print("\(display.awake ? "ついている" : "消えている")（\(display.text)）")
        exit(0)
    default:
        FileHandle.standardError.write("知らない引数: \(mode)（--render、--poll、--others、--print-path、--display-state）\n".data(using: .utf8)!)
        exit(2)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
