// Modified from upstream Splash for the Splash 自在版 fork, 2026-12-18.
import SwiftUI
import UniformTypeIdentifiers

/// The width of the Server screen's column.
private let column: CGFloat = 640

/// The Server screen, where the window opens: the models on this Mac to pick from, how they
/// start, the suggested ones this Mac can run to download, and, under them all, what runs with
/// Start, Stop and Switch. Models start and change here, from the menu bar's panel
/// (`MenuBarPanel`) and from the composer (`EngineSlot`), with the same launch options and by the
/// same rule (`AppState.canStart`).
struct ServerView: View {
    @Environment(AppState.self) private var state
    @State private var download: DownloadTarget?
    /// For pictures of the screen: the launch options' Advanced group and the request log open.
    var advanced = false

    var body: some View {
        GroupedPage(column: column) {
            ServerSections(advanced: advanced, download: $download)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !state.installed.isEmpty || state.server.running {
                VStack(spacing: 0) {
                    Divider()
                    ControlBar()
                }
                .background(.bar)
            }
        }
        .onAppear { state.refresh() }
        .sheet(item: $download) { DownloadSheet(target: $0) }
    }
}

/// The Server screen's sections, in the hierarchy of its page (`GroupedPage`), where they change
/// shape as one: rows and sections fade in and out as the models, downloads and options change, the
/// rows after them moving along; as the server's stage changes too, as the rest of the window does
/// (`MainView`).
private struct ServerSections: View {
    @Environment(AppState.self) private var state
    let advanced: Bool
    @Binding var download: DownloadTarget?

    var body: some View {
        let suggestions = state.catalog.suggestions(memory: Catalog.memory)
        let installedNames = Set(state.installed.map { state.catalog.name(of: $0.id) })
        let available = suggestions.filter {
            !installedNames.contains($0.name) && $0.id != state.installer.model && $0.id != state.arriving
        }
        let first = state.installed.isEmpty
        let failed = if case .failed = state.server.phase { true } else { false }
        let warming = state.server.phase == .starting && state.server.step == .warming
        Group {
            if state.server.phase == .ready {
                ActivitySection(advanced: advanced)
            }
            // A model its check for updates is giving its tower or draft says so in the download's row.
            let awaitingVision = state.awaitingVision.filter { $0.id != state.installer.model }
            let awaitingDraft = state.awaitingDraft.filter { $0.id != state.installer.model }
            if first || failed || warming || state.installer.failure != nil || state.installer.finished != nil
                || state.installer.running || state.keyProblem != nil || !awaitingVision.isEmpty || !awaitingDraft.isEmpty {
                GroupedSection {
                    if let problem = state.keyProblem {
                        NoticeRow(title: "Splash 无法使用它的 API 密钥",
                                  message: "钥匙串提示：\(problem) 请允许 Splash 使用它，然后重试。",
                                  action: ("重试", state.retryKey))
                    }
                    if case .failed(let message) = state.server.phase, let model = state.server.model {
                        // What its failure says would help: a start that would fit, or, for files on
                        // this Mac Splash can't serve, the start without the projector or draft
                        // chosen for them, else taking them off the list.
                        NoticeRow(title: "\(state.displayName(of: model)) 遇到了问题", message: message,
                                  log: .server, dismiss: state.server.dismissFailure,
                                  action: state.server.remedy.map { remedy in (remedy.title, { state.retry(model, with: remedy) }) })
                    }
                    if warming { WarmupRow() }
                    if let failure = state.installer.failure {
                        let name = state.displayName(of: failure.model)
                        switch state.installer.work {
                        case .download:
                            NoticeRow(title: "\(name) 无法下载", message: failure.message, log: .downloads,
                                      dismiss: state.installer.dismissFailure,
                                      action: ("重新下载", { state.download(failure.model) }))
                        case .component(let kind, let model):
                            NoticeRow(title: "无法下载 \(failure.model)，用于 \(state.displayName(of: model))",
                                      message: failure.message, log: .downloads, dismiss: state.installer.dismissFailure,
                                      action: state.isInstalled(model) ? ("重新下载", {
                                          state.downloadComponent(kind, repo: failure.model, for: model)
                                      }) : nil)
                        case .check:
                            NoticeRow(title: "Splash 无法检查 \(name) 的更新", message: failure.message,
                                      log: .downloads, dismiss: state.installer.dismissFailure,
                                      action: ("再次检查", { state.checkForUpdates(failure.model) }))
                        case .removal:
                            NoticeRow(title: "Splash 无法删除 \(name)", message: failure.message, log: .downloads,
                                      dismiss: state.installer.dismissFailure)
                        }
                    }
                    if let finished = state.installer.finished {
                        FinishedRow(model: finished.model, result: finished.result)
                    }
                    ForEach(awaitingVision) { model in
                        // One download at a time, and the model that runs is updated once stopped.
                        let serving = state.serving(model.id)
                        NoticeRow(quietSymbol: "photo", title: "\(state.displayName(of: model.id)) 已安装为仅文本",
                                  message: "Splash 现在可以提供它的图片了。\(serving ? "先停止它，再更新" : "更新")它，以添加视觉塔。",
                                  action: serving || !state.ready || state.installer.running
                                      ? nil : ("更新", { state.checkForUpdates(model.id) }))
                    }
                    ForEach(awaitingDraft) { model in
                        let serving = state.serving(model.id)
                        NoticeRow(quietSymbol: "hare", title: "\(state.displayName(of: model.id)) 在使用旧草稿模型",
                                  message: "Splash 为它准备了新草稿模型，每步可接受更多 token。\(serving ? "先停止它，再更新" : "更新")它，以下载草稿模型。",
                                  action: serving || !state.ready || state.installer.running
                                      ? nil : ("更新", { state.checkForUpdates(model.id) }))
                    }
                    if state.installer.running { DownloadRow() }
                } header: {
                    if first { welcome }
                }
            }
            if !first {
                GroupedSection {
                    ForEach(state.installed) { model in
                        ModelRow(model: model) { download = .component($0, model: model.id) }
                    }
                } header: {
                    SectionTitle(text: "这台 Mac 上的模型")
                } footer: {
                    otherModels
                }
                LaunchOptions(advanced: advanced, expanded: advanced ? Set(LaunchOption.Section.allCases) : [])
            }
            GroupedSection {
                ForEach(available, id: \.id) { variant in
                    SuggestedRow(variant: variant, recommended: variant == suggestions.first,
                                 lead: first && !state.installer.running && !state.findingCachedModels && variant == suggestions.first)
                }
            } header: {
                if !available.isEmpty { SectionTitle(text: "可下载") }
            } footer: {
                if suggestions.isEmpty, let minimum = state.catalog.minimumMemory {
                    Text("推荐模型需要至少 \(minimum) GB 内存的 Mac；这台有 \(Catalog.memory) GB。")
                }
                if first { otherModels }
            }
        }
        .transition(Motion.comingAndGoing)
        .animation(Motion.settle, value: Layout(installed: state.installed.map(\.id), downloading: state.installer.running,
                                                warming: warming, failure: state.installer.failure?.message,
                                                finished: state.installer.finished != nil,
                                                keyProblem: state.keyProblem, finding: state.findingCachedModels,
                                                options: state.options, family: state.family(of: state.selection)))
        .animation(Motion.settle, value: state.server.stage)
    }

    /// What the screen holds besides the server's stage: the models, a download, a start's warm-up,
    /// a problem or what a check or a deletion did, and the launch options, those the family of the
    /// model picked uses; the model picked is not in it, so that picking one of the same family is
    /// immediate.
    private struct Layout: Equatable {
        var installed: [String]
        var downloading: Bool
        var warming: Bool
        var failure: String?
        var finished: Bool
        var keyProblem: String?
        var finding: Bool
        var options: ServeSettings
        var family: ModelFamily
    }

    /// Ways to models the list doesn't offer: one from Hugging Face by its ID, or files on this Mac.
    private var otherModels: some View {
        HStack(spacing: 4) {
            Button("下载其他模型…") { download = .model }
                .disabled(state.installer.running || !state.ready)
            Button("添加本地模型…", action: addLocal)
                .disabled(!state.ready)
        }
        .buttonStyle(.hover)
        .foregroundStyle(.tint)
        .padding(.leading, -6)
    }

    /// Asks for model files on this Mac: a GGUF file, or the folder of an MLX or GGUF model.
    private func addLocal() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [.folder] + (UTType(filenameExtension: "gguf").map { [$0] } ?? [])
        panel.prompt = "添加"
        panel.message = "请选择一个 GGUF 文件，或 MLX / GGUF 模型所在的文件夹。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        state.addLocal(url)
    }

    /// The screen's heading before a model is on this Mac, while the ones other tools left are
    /// looked for and after.
    private var welcome: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("欢迎使用 Splash")
                .font(.title2.weight(.semibold))
                .foregroundStyle(.primary)
            if state.findingCachedModels {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("正在查找这台 Mac 上已有的模型…")
                }
                .font(.body)
                .foregroundStyle(.secondary)
            } else {
                Text("Splash 在这台 Mac 上私密运行 AI 模型。下载一个即可开始。")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
        }
        .textCase(nil)
        .padding(.top, 12)
        .padding(.bottom, 16)
    }
}

/// Under the screen, in two lines: the model running, or the one picked, and what it does, with
/// what to do next: start it or try again, cancel, stop, switch to the one picked, restart with
/// changed options, open a coding agent, or chat.
private struct ControlBar: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let server = state.server
        let model = server.running ? server.model : state.selection
        HStack(spacing: 12) {
            StatusMark(look: look, since: server.since)
            VStack(alignment: .leading, spacing: 2) {
                // At its end, as the Server button cuts the model's name.
                Text(model.map(state.displayName(of:)) ?? "")
                    .font(.headline)
                    .truncationMode(.tail)
                detail
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            actions.fixedSize()
        }
        .lineLimit(1)
        .controlSize(.large)
        .padding(.horizontal, 10)
        .frame(maxWidth: column - 40)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        // Its words and buttons change at once, as a control's title does: cross-faded as the
        // server's stage changed the window (`MainView`), the old ones drew over the new.
        .transaction { $0.animation = nil }
    }

    /// Whether the model picked is the one that failed, so that Start tries it again.
    private var failedPicked: Bool {
        if case .failed = state.server.phase { state.server.model == state.selection } else { false }
    }

    /// Whether the server's failure is of another model than the one the bar names, which then
    /// shows as not running.
    private var othersFailure: Bool {
        if case .failed = state.server.phase { !failedPicked } else { false }
    }

    private var look: MarkLook { othersFailure ? .off : state.serverStatus.look }

    @ViewBuilder private var detail: some View {
        let server = state.server
        switch server.phase {
        case .starting:
            // The step, with its seconds once it takes long enough to wonder about.
            let step = server.step.rawValue
            TimelineView(.periodic(from: server.stepSince, by: 1)) { context in
                let seconds = Int(context.date.timeIntervalSince(server.stepSince))
                Text(seconds < 3 ? "\(step)…" : "\(step) · \(seconds)s").monospacedDigit()
            }
            .help(server.step.note ?? "")
        case .ready where !server.recovering:
            HStack(spacing: 4) {
                Text(verbatim: "\(server.serving.rawValue) · 端口 \(server.settings.port)")
                    .help(server.asleep ? "它空闲时已释放内存，下一条消息时重新加载。" : "")
                CopyButton(copy: state.copyAPIAddress)
                    .buttonStyle(.hover)
                    .help("复制 API 地址：\(state.apiAddress)")
                    .accessibilityLabel("复制 API 地址")
            }
        case .failed where othersFailure:
            Text("未运行")
        default:
            Text(state.serverStatus.phrase)
        }
    }

    @ViewBuilder private var actions: some View {
        let server = state.server
        switch server.phase {
        case .stopped, .failed:
            Button { if let model = state.selection { state.start(model) } } label: {
                Text(failedPicked ? "重试" : "启动").frame(maxWidth: 240)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!(state.selection.map(state.canStart) ?? false))
        case .starting:
            LateButton(title: "取消") { state.stop() }
        case .stopping:
            if server.next != nil { LateButton(title: "取消") { state.stop() } }
        case .ready:
            if let selection = state.selection, selection != server.model {
                Button("停止") { state.stop() }
                Button { state.start(selection) } label: {
                    Text("切换到 \(state.displayName(of: selection))").frame(maxWidth: 240)
                }
                    .buttonStyle(.borderedProminent)
                    .disabled(!state.canStart(selection))
            } else {
                AgentsPopup()
                Button("停止") { state.stop() }
                if state.optionsChanged, let model = server.model {
                    Button("重启后生效") { state.start(model) }
                        .buttonStyle(.borderedProminent)
                        .disabled(!state.canStart(model))
                } else {
                    Button("打开聊天") { state.section = .chat }.buttonStyle(.borderedProminent)
                }
            }
        }
    }
}

/// A button that takes clicks half a second after it shows: one that takes the place of the button
/// just clicked would take the second click of a double click.
private struct LateButton: View {
    let title: String
    let action: () -> Void
    @State private var armed = false

    var body: some View {
        Button(title) { if armed { action() } }
            .task {
                try? await Task.sleep(for: .milliseconds(500))
                armed = true
            }
    }
}

/// What the model that runs has done: its figures and its requests. It reads them itself, so that a
/// poll or a request finishing redraws this section alone, not the whole screen.
private struct ActivitySection: View {
    @Environment(AppState.self) private var state
    let advanced: Bool

    var body: some View {
        GroupedSection {
            ActivityFigures(activity: state.server.activity, context: state.server.context)
            RequestLog(requests: state.server.requests, totals: RequestLog.totals(state.server.activity, requests: state.server.requests),
                       open: advanced)
        } header: {
            SectionTitle(text: "活动")
        }
    }
}

/// How the model that runs does since it started: how fast it answers and reads prompts on average,
/// how soon an answer starts; the context limit it serves, and the memory it holds now.
private struct ActivityFigures: View {
    let activity: Server.Activity
    let context: Int?

    var body: some View {
        let latency = activity.firstToken.map(Format.latency)
        let memory = activity.memory.map { Format.parts(Format.memory($0)) }
        HStack(spacing: 0) {
            Figure(value: activity.generation.map(Format.whole), unit: "tok/s", caption: "正在回答",
                   help: "模型启动以来的平均值")
            Figure(value: activity.reading.map(Format.whole), unit: "tok/s", caption: "正在阅读提示",
                   help: "模型启动以来的平均值")
            Figure(value: latency?.0, unit: latency?.1, caption: "到首个 token", help: "模型启动以来的中位数")
            Figure(value: context.map(ContextLength.figure), caption: "上下文上限", help: "一段对话能容纳的 token 数")
            Figure(value: memory?.0, unit: memory?.1, caption: "内存", help: "引擎当前在内存中占用的量")
        }
        .padding(.vertical, 6)
        .animation(Motion.settle, value: activity)
    }
}

/// The requests since the model started, their totals on the row, and when opened, a line for
/// each in a box of its own that scrolls, from the top down, following the latest once full.
struct RequestLog: View {
    let requests: [ServedRequest]
    let totals: String?
    @State var open = false

    var body: some View {
        DisclosureRow(title: "请求", open: $open, detail: totals)
        if open {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if requests.isEmpty {
                        Text("暂无请求。").font(.callout).foregroundStyle(.tertiary).frame(height: 22)
                    }
                    ForEach(requests) { request in
                        RequestRow(request: request)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
            .frame(height: 180)
            .defaultScrollAnchor(.top, for: .alignment)
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
        }
    }

    /// How many requests the model answered, as the status counts them and the menu bar's panel
    /// says, the tokens they wrote and read, those taken from the cache, and the rows of `requests`
    /// running; none before the first. The rows are no count of the requests answered: they keep
    /// the latest 1,000 (`ServedRequest.kept`), and those refused too.
    static func totals(_ activity: Server.Activity, requests: [ServedRequest]) -> String? {
        guard activity.served > 0 || !requests.isEmpty else { return nil }
        let running = requests.count(where: \.running)
        var parts = [activity.served.formatted(), "\(Format.count(activity.generated)) 个输出 token", "\(Format.count(activity.read)) 输入"]
        if activity.cached > 0 { parts.append("\(Format.count(activity.cached)) 已缓存") }
        if running > 0 { parts.append("\(running) 个运行中") }
        return parts.joined(separator: " · ")
    }
}

/// A request as a line: when it came; while it runs, a spinner and how far it has got, reading
/// its prompt or answering, or why it waits; once it ended, the tokens it wrote, how fast, how soon
/// and from how much prompt, or that it was cancelled, or why it failed, or that it runs again on
/// the restarted engine, in a row of its own, the server's line a hover away, or that it ended,
/// where that line never came.
private struct RequestRow: View {
    let request: ServedRequest

    var body: some View {
        HStack(spacing: 8) {
            Text(request.time).font(.subheadline).foregroundStyle(.tertiary).frame(width: 56, alignment: .leading)
            if let end = request.end {
                switch end.outcome {
                case .cancelled:
                    Text("已取消").foregroundStyle(.secondary)
                case .retried:
                    Text("引擎重启后重新运行").foregroundStyle(.secondary)
                case .error:
                    Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor).font(.system(size: 11))
                    Text(end.message ?? "").foregroundStyle(.secondary)
                case .done, .started:
                    Text(tokens(end.output ?? 0))
                    Text(Self.facts(end)).foregroundStyle(.secondary)
                }
            } else if request.gone {
                Text("已结束").foregroundStyle(.secondary)
            } else {
                let input = request.input ?? 0
                ProgressView().controlSize(.mini)
                switch request.stage {
                case .waiting(let why):
                    Text(why)
                    Text("\(input.formatted()) 输入").foregroundStyle(.secondary)
                case .reading(let read):
                    Text("正在阅读 \(Int(Double(read) / Double(max(input, 1)) * 100))%")
                    Text("\(read.formatted()) of \(input.formatted()) 输入").foregroundStyle(.secondary)
                case .answering(let written):
                    Text(tokens(written))
                    Text("正在回答 · 已输入 \(input.formatted())").foregroundStyle(.secondary)
                }
            }
        }
        .font(.callout)
        .monospacedDigit()
        .lineLimit(1)
        .frame(height: 22)
        .help(request.end?.raw ?? "")
        .contextMenu {
            if let line = request.end?.raw {
                Button("复制本行") { NSPasteboard.put(line) }
            }
        }
    }

    private static func facts(_ end: RequestEntry) -> String {
        [end.rate.map { "\($0.formatted(.number.precision(.fractionLength(1)))) tok/s" },
         end.firstToken.map { "首个 \(Format.seconds($0))" },
         end.input.map { "\($0.formatted()) 输入" },
         end.cached.flatMap { $0 > 0 ? "\($0.formatted()) 已缓存" : nil }]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

/// So many tokens, as a request's line says them.
private func tokens(_ count: Int) -> String {
    "\(count.formatted()) \(count == 1 ? "token" : "token")"
}

/// The coding agents to open on the model that runs, in the drawer's terminals, in the folder they
/// work in, which it names; that folder to choose; and the model's API address to copy.
private struct AgentsPopup: View {
    @Environment(AppState.self) private var state
    private static let folder = "folder", copy = "copy"

    var body: some View {
        let folder = state.agentFolder?.lastPathComponent
        PopupMenu(header: folder.map { "在 \($0) 中打开" } ?? "在终端中打开",
                  items: Agent.allCases.map { PopupItem(id: $0.rawValue, title: folder == nil ? "\($0.title)…" : $0.title) }
                      + [PopupItem(id: Self.folder, title: "选择文件夹…", separated: true),
                         PopupItem(id: Self.copy, title: "复制 API 地址", separated: true)],
                  chosen: nil, above: true) { choice in
            if let agent = Agent(rawValue: choice) {
                state.open(agent)
            } else if choice == Self.folder {
                state.chooseAgentFolder()
            } else {
                state.copyAPIAddress()
            }
        } label: {
            HStack(spacing: 4) {
                Text("编程智能体")
                MenuChevron()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
        }
        .fixedSize()
        .help("在抽屉终端中打开一个编程智能体，并连接到此模型")
    }
}

/// A section's title, the same in every state of the screen.
struct SectionTitle: View {
    let text: String

    var body: some View {
        Text(text).font(.headline).foregroundStyle(.primary).textCase(nil)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Something that ended: why it failed, or how it went, in a line or three, with any log and a way
/// out.
private struct NoticeRow: View {
    @Environment(AppState.self) private var state
    /// In place of the warning sign, the quieter symbol of something that only says how it went.
    var quietSymbol: String?
    let title: String
    let message: String
    /// The log that says more, which Show Log opens in the window's drawer.
    var log: LogSource?
    var dismiss: (() -> Void)?
    /// The way out, with its button's title.
    var action: (title: String, run: () -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if let quietSymbol {
                Image(systemName: quietSymbol).foregroundStyle(.secondary)
            } else {
                Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(3)
                    .help(message)
            }
            Spacer(minLength: 12)
            if let log {
                Button("显示日志") { state.showLog(log) }
            }
            if let action { Button(action.title, action: action.run) }
            if let dismiss {
                Button(action: dismiss) { Image(systemName: "xmark") }
                    .buttonStyle(.hover)
                    .foregroundStyle(.secondary)
                    .help("关闭")
                    .accessibilityLabel("关闭")
            }
        }
        .padding(.vertical, 4)
    }
}

private struct DownloadRow: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let installer = state.installer
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                let name = installer.model.map(state.displayName(of:)) ?? ""
                // A check says so until it finds something to download.
                Text(installer.work.phrase(name, downloading: installer.progress != nil))
                    .font(.headline)
                Spacer()
                // A deletion is quick, and cut short it would leave files no one uses.
                if installer.work != .removal { Button("取消") { installer.cancel() } }
            }
            if let progress = installer.progress {
                ProgressView(value: progress.fraction)
            } else {
                ProgressView().progressViewStyle(.linear)
            }
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(caption).font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .padding(.vertical, 4)
    }

    private var caption: String {
        let installer = state.installer
        guard let progress = installer.progress else {
            if let draft = installer.draftProgress {
                return "正在下载它的草稿模型：\(Format.size(draft.done)) / \(Format.size(draft.total))"
            }
            switch installer.work {
            case .download, .component: return "正在准备下载…"
            case .check: return "正在询问 Hugging Face…"
            case .removal: return "正在移除它的文件…"
            }
        }
        let amount = "\(Format.size(progress.done)) of \(Format.size(progress.total))"
        guard let remaining = installer.remaining else { return amount }
        if remaining < .seconds(60) { return "\(amount) — 还剩不到一分钟" }
        let time = remaining.formatted(.units(allowed: [.hours, .minutes], width: .wide, maximumUnitCount: 1))
        return "\(amount) — 还剩约 \(time)"
    }
}

/// A start's warm-up: how far it is, as the engine counts its steps (`Server.warmup`), and why it
/// can take long. A step is one of the commands it runs, so the bar moves by them, not by time.
private struct WarmupRow: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let server = state.server
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("正在预热 \(server.model.map(state.displayName(of:)) ?? "")").font(.headline)
                Spacer()
                if let warmup = server.warmup {
                    Text("\(warmup.steps_done) of \(warmup.steps) 步").foregroundStyle(.secondary).monospacedDigit()
                }
            }
            if let warmup = server.warmup {
                ProgressView(value: Double(warmup.steps_done), total: Double(warmup.steps))
            } else {
                ProgressView().progressViewStyle(.linear)
            }
            Text(server.step.note ?? "").font(.callout).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

/// A model on this Mac, to pick for Start: its name, and under it its Hugging Face ID, which tells its
/// variants apart, and its size; what the server does with it and the check of the one picked at
/// the right.
private struct ModelRow: View {
    @Environment(AppState.self) private var state
    let model: InstalledModel
    let download: (ModelComponent) -> Void
    @State private var hovering = false
    /// Whether the question to delete the model asks.
    @State private var deleting = false

    var body: some View {
        let selected = state.selection == model.id
        let files = state.modelFiles[model.id]
        // A projector, which Text only leaves out of the start, says so.
        let projector = files?.projector.map { _ in state.settings(for: model.id).textOnly ? "投影器关（仅文本）" : "带投影器" }
        let detail = ([model.id, model.missing ? "未找到" : model.bytes.map(Format.size), projector,
                       files?.draft.map { _ in "带草稿模型" }, files?.lora.map { _ in "LoRA" },
                       files?.chatTemplate.map { _ in "自定义模板" }] as [String?])
            .compactMap { $0 }.joined(separator: " · ")
        Button { state.selection = model.id } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.catalog.name(of: model.id))
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Text(phase ?? "").foregroundStyle(.secondary)
                // Room for the menu's button, which shows under the pointer, so that nothing moves.
                Color.clear.frame(width: 24, height: 24)
                // One check at a time: it shows within `quick` and leaves at once.
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.tint)
                    .frame(width: 16)
                    .opacity(selected ? 1 : 0)
                    .animation(selected ? Motion.quick : nil, value: selected)
            }
            // Its words change in place, and the room they take from the name and the ID with
            // them: animated with the page, a phrase that came or grew (Starting…, Warming up ·
            // 3 of 10) slid in over the check, the ID's line, cut anew, morphed off its row over
            // the next one, and a phrase that faded drew over the rows moving past it. The row
            // moves with the page as one (`geometryGroup`), its content laid out in it at once;
            // without the group, its content would leave the row for where it ends up.
            .transaction { $0.animation = nil }
            .geometryGroup()
        }
        // The highlight kept while the pointer is on the menu's button.
        .buttonStyle(.hoverRow(hovered: hovering))
        .overlay(alignment: .trailing) {
            // Before the check.
            if hovering { RowMenuButton(trailing: 8 + 16 + 8) { actions } }
        }
        .onHover { hovering = $0 }
        .hoverRowAligned()
        .accessibilityLabel("\(state.displayName(of: model.id)), \(detail)")
        .accessibilityValue(phase ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(state.catalog.about(of: model.id) ?? model.id)
        .contextMenu { actions }
        // The question goes where its answer no longer could, as a start begun from the menu bar.
        .onChange(of: state.canDelete(model.id)) { _, can in if !can { deleting = false } }
        .confirmationDialog("要删除 \(state.displayName(of: model.id)) 吗？", isPresented: $deleting) {
            Button("删除", role: .destructive) { state.delete(model.id) }
        } message: {
            Text("这会移除模型的文件\(model.bytes.map { " (\(Format.size($0)))" } ?? "")，它来自 Hugging Face 缓存 "
                + "供 splash 命令和其他应用使用。Splash 会保留与其他模型共享的文件 "
                + "以及单独下载的草稿模型或 LoRA 适配器。")
        }
    }

    /// The row menu and right click offer the same per-model choices.
    @ViewBuilder private var actions: some View {
        if model.gguf && model.local {
            fileChoice("视觉投影器", \.projector, reset: "移除视觉投影器",
                       message: "为此模型选择 GGUF 视觉投影器，例如 mmproj-BF16.gguf。")
        }
        componentMenu(.draft)
        componentMenu(.lora)
        fileChoice("聊天模板", \.chatTemplate, reset: "使用默认聊天模板",
                   message: "为此模型选择一个 Jinja 模板，下次模型启动时生效。")
        Divider()
        if model.local {
            Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: model.id)]) }
            Button("从列表移除") { state.removeLocal(model.id) }
        } else {
            let busy = !state.ready || state.installer.running || state.serving(model.id)
            Button("检查更新") { state.checkForUpdates(model.id) }
                .disabled(busy)
            CopyModelID(id: model.id)
            Divider()
            Button("删除…", role: .destructive) { deleting = true }
                .disabled(!state.canDelete(model.id))
        }
    }

    /// Keep the current folder in the menu even when it came from this Mac, outside the Hub cache.
    private func componentMenu(_ kind: ModelComponent) -> some View {
        let selection = Binding(get: { state.componentPath(kind, for: model.id) },
                                set: { state.setComponent(kind, path: $0, for: model.id) })
        let changing = state.installer.running && state.installer.work == .component(kind, model: model.id)
        // A nested inline Picker in this context menu produces disabled items on macOS.
        func option(_ label: String, _ path: String?) -> some View {
            Button { selection.wrappedValue = path } label: {
                if selection.wrappedValue == path {
                    Label(label, systemImage: "checkmark")
                } else {
                    Text(verbatim: label)
                }
            }
        }
        return Menu(kind.title) {
            let installed = state.components(kind)
            option(kind == .draft ? "自动" : "无", nil)
            if let current = selection.wrappedValue, !installed.contains(where: { $0.path == current }) {
                option(URL(filePath: current).lastPathComponent, current).help(current)
            }
            ForEach(installed, id: \.path) { item in
                option(item.repo, item.path).help(item.path)
            }
            Divider()
            Button("选择本地文件夹…") {
                let message = kind == .draft ? "为此模型选择 DFlash2 草稿模型所在的文件夹。"
                    : "请选择包含 adapter_config.json 和 adapter_model.safetensors 的 PEFT 文件夹。"
                choose(selection, directory: true, message: message)
            }
            Button("从 Hugging Face 下载…") { download(kind) }
                .disabled(state.installer.running || !state.ready)
        }
        .disabled(changing || state.removing(model.id))
    }

    /// A projector or template only needs a submenu once there is a file to change or clear.
    @ViewBuilder private func fileChoice(_ title: String, _ key: WritableKeyPath<AppState.ModelFiles, String?>,
                                         reset: String, message: String) -> some View {
        let file = Binding(get: { state.modelFiles[model.id]?[keyPath: key] },
                           set: { state.modelFiles[model.id, default: AppState.ModelFiles()][keyPath: key] = $0 })
        if let path = file.wrappedValue {
            Menu(title) {
                Text(URL(filePath: path).lastPathComponent).help(path)
                Button("更改…") { choose(file, projector: key == \.projector, message: message) }
                Button(reset) { file.wrappedValue = nil }
            }
        } else {
            Button("选择 \(title)…") { choose(file, projector: key == \.projector, message: message) }
        }
    }

    private func choose(_ file: Binding<String?>, directory: Bool = false, projector: Bool = false, message: String) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = !directory
        panel.canChooseDirectories = directory
        if projector {
            panel.allowedContentTypes = UTType(filenameExtension: "gguf").map { [$0] } ?? []
        }
        if let path = file.wrappedValue {
            panel.directoryURL = URL(filePath: path).deletingLastPathComponent()
        } else if model.local {
            let url = URL(filePath: model.id)
            panel.directoryURL = model.id.hasSuffix(".gguf") ? url.deletingLastPathComponent() : url
        }
        panel.prompt = "选择"
        panel.message = message
        guard panel.runModal() == .OK, let url = panel.url else { return }
        file.wrappedValue = url.path
    }

    /// What the server does with this model, if anything.
    private var phase: String? {
        let server = state.server
        if server.next == model.id && server.model != model.id { return "接下来" }
        guard server.running, server.model == model.id, server.phase != .stopped else { return nil }
        // Switched away from, it says Stopping…: the next model's own row says Up next.
        if server.phase == .stopping, server.next != model.id { return "正在停止…" }
        return state.serverStatus.phrase
    }
}

private struct SuggestedRow: View {
    @Environment(AppState.self) private var state
    let variant: Catalog.Variant
    let recommended: Bool
    let lead: Bool

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(variant.name)
                Text(([recommended ? "推荐" : nil, variant.about, Format.size(Format.gigabytes(variant.size))]
                    as [String?]).compactMap { $0 }.joined(separator: " · "))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 16)
            Button("下载") { state.download(variant.id) }
                .disabled(state.installer.running || !state.ready)
                .help(state.downloadStatus.map { "一次一个：\($0)" } ?? "")
                .prominent(lead)
        }
        .help(variant.id)
        .contextMenu { CopyModelID(id: variant.id) }
    }
}

/// What a check for updates or a deletion did, as the installer reported it: the model downloaded
/// what had moved on, which its next start uses, had it all, couldn't be checked or updated, where
/// the log says why, or was deleted, freeing the space its files took unless other models or tools
/// use them.
private struct FinishedRow: View {
    @Environment(AppState.self) private var state
    let model: String
    let result: Installer.Result

    var body: some View {
        let words = Installer.words(result, name: state.displayName(of: model))
        NoticeRow(quietSymbol: words.done ? "checkmark.circle.fill" : "exclamationmark.circle.fill", title: words.title,
                  message: words.detail, log: words.done ? nil : .downloads, dismiss: state.installer.dismissFinished)
    }
}

private struct CopyModelID: View {
    let id: String

    var body: some View {
        Button("复制模型 ID") { NSPasteboard.put(id) }
    }
}

/// Bind a component download to the row that opened the sheet, regardless of which model is selected.
private enum DownloadTarget: Hashable, Identifiable {
    case model
    case component(ModelComponent, model: String)

    var id: Self { self }
}

/// A model may specify a variant after the colon, a LoRA a folder within its repository.
private func repository(_ input: String, acceptingSuffix: (Substring) -> Bool) -> String? {
    let text = String(input.trimmingCharacters(in: .whitespaces).trimmingPrefix("https://huggingface.co/"))
    let parts = text.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
    guard let id = parts.first,
          id.wholeMatch(of: /[A-Za-z0-9_](?:[A-Za-z0-9._-]*[A-Za-z0-9_])?\/[A-Za-z0-9_](?:[A-Za-z0-9._-]{0,94}[A-Za-z0-9_])?/) != nil,
          !id.contains(".."), !id.contains("--"), !id.hasSuffix(".git") else { return nil }
    if let suffix = parts.dropFirst().first, !acceptingSuffix(suffix) { return nil }
    return text
}

extension ModelComponent {
    nonisolated func repositoryID(_ input: String) -> String? {
        repository(input) { folder in
            // Match the installer's relative path rules, including empty and whitespace-only parts.
            let forbidden = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "\\:*?[]"))
            return self == .lora && folder.rangeOfCharacter(from: forbidden) == nil &&
                folder.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
                    $0 != "." && $0 != ".." && !$0.allSatisfy(\.isWhitespace)
                }
        }
    }
}

private struct DownloadSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    let target: DownloadTarget
    @State private var input = ""
    @FocusState private var focused: Bool

    var body: some View {
        Form {
            Section {
                TextField(target == .model ? "模型" : "仓库", text: $input, prompt: Text(prompt))
                    .monospaced()
                    .focused($focused)
                    .onSubmit(download)
            } header: {
                switch target {
                case .model: Text("下载其他模型").font(.headline)
                case .component(let kind, _): Text("下载 \(kind.title)").font(.headline)
                }
            } footer: {
                switch target {
                case .model:
                    Text("Splash 能运行的任何 Hugging Face 模型，例如 unsloth/Qwen3.8-27B-GGUF:UD-Q4_K_M。")
                case .component(_, let model):
                    Text("下次 \(state.displayName(of: model)) 启动时生效。")
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .onAppear { focused = true }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("下载", action: download).disabled(id == nil)
            }
        }
    }

    private var prompt: String {
        switch target {
        case .model: "所有者/模型 或 所有者/模型:变体"
        case .component(.draft, _): "owner/name"
        case .component(.lora, _): "所有者/名称 或 所有者/名称:de/peft"
        }
    }

    private var id: String? {
        guard state.ready, !state.installer.running else { return nil }
        switch target {
        case .model:
            return repository(input) { variant in
                !variant.contains("..") && variant.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]{0,63}/) != nil
            }
        case .component(let kind, let model):
            return state.isInstalled(model) ? kind.repositoryID(input) : nil
        }
    }

    private func download() {
        guard let id else { return }
        switch target {
        case .model: state.download(id)
        case .component(let kind, let model): state.downloadComponent(kind, repo: id, for: model)
        }
        dismiss()
    }
}

extension View {
    /// The screen's one prominent button.
    @ViewBuilder func prominent(_ on: Bool) -> some View {
        // No Return for it: a key pressed in a drawer's terminal or a field must not start a download.
        if on { buttonStyle(.borderedProminent) } else { self }
    }
}
