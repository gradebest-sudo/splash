import Foundation
import Security
import SystemConfiguration

/// The keys of what the app keeps in UserDefaults.
enum Preference {
    /// The model picked on the Server screen, the one Start starts.
    static let model = "model"
    /// The model files on this Mac the user added, by path, which `splash serve` prepares.
    static let localModels = "localModels"
    /// Per-model file choices, keyed by path or installed model ID. Keep the original defaults key.
    static let localModelFiles = "localModelFiles"
    static let components = "downloadedModelComponents"
    static let agentFolder = "agentFolder"
    /// Whether the Chat shows its sidebar.
    static let sidebar = "sidebar"
    /// The reasoning effort chosen for each model, by its ID; none for its default.
    static let efforts = "efforts"
    /// The launch options set, by flag (`ServeSettings`).
    static let launchOptions = "launchOptions"
    /// The server and the download the app runs (`ChildRecord`), kept until they exit, to stop
    /// them on the next launch should the app quit without stopping them.
    static let serverPID = "serverPID"
    static let installerPID = "installerPID"
    /// The port of the server an app before 1.6 kept beside its ID alone (`Server.stopLeftover`).
    static let olderServerPort = "serverPort"
}

/// How a model starts: `splash serve --model MODEL --port PORT --offline` and the launch options
/// set, each an option of `LaunchOption.all`; one not set is the server's default. The API key is
/// kept in the Keychain (`AppState` reads and writes it) and reaches the server in its environment,
/// never its command line.
struct ServeSettings: Equatable {
    static let defaultPort = 8000

    /// The value of each option set, by its flag: "true" for a switch that is on, the value
    /// `splash serve` takes otherwise.
    var values: [String: String] = [:]
    var apiKey: String?
    /// The files of model files on this Mac that only their own start passes: a GGUF's vision
    /// projector (`--mmproj`), which Text only leaves out (`textOnly`), and a draft in place of its
    /// family's (`--draft-model`).
    var projector: String?
    var draft: String?
    var lora: String?
    /// A template overrides rendering at launch, for both local and downloaded models.
    var chatTemplate: String?
    /// Whether the model takes Weights (`--weights`), as one does whose 16-bit weights Auto loads
    /// in 8 bits (`ModelFamily.weights`), which its start's settings say (`AppState.settings`):
    /// what a start that ran out of this Mac's memory with them as stored can set
    /// (`Server.problem`).
    var takesWeights = false

    /// Whether the model starts without its vision, as Text only has it (`--language-only`), which
    /// `splash serve` refuses beside a vision projector.
    var textOnly: Bool { values["--language-only"] == "true" }

    /// The vision projector a start passes: none under Text only.
    var passedProjector: String? { textOnly ? nil : projector }

    subscript(flag: String) -> String? {
        get { values[flag] }
        set { values[flag] = newValue }
    }

    var port: Int { values["--port"].flatMap(Int.init) ?? Self.defaultPort }

    /// The options UserDefaults keeps, of the flags the app offers and values they take; no key.
    /// Finish thinking was a switch in earlier versions: one kept on is Always.
    static func current(_ defaults: UserDefaults) -> ServeSettings {
        var kept = defaults.dictionary(forKey: Preference.launchOptions) as? [String: String] ?? [:]
        if kept["--strict-thinking"] == "true" { kept["--strict-thinking"] = "on" }
        return ServeSettings(values: kept.filter { flag, value in LaunchOption.all.contains { $0.flag == flag && $0.accepts(value) } })
    }

    /// Keeps the options in UserDefaults; the key is kept apart.
    func save(_ defaults: UserDefaults) {
        defaults.set(values, forKey: Preference.launchOptions)
    }

    var localFiles: [String] {
        (passedProjector.map { ["--mmproj", $0] } ?? []) + componentArguments
    }

    /// A Hub snapshot and a user-picked folder both reach the launcher as local paths.
    private var componentArguments: [String] {
        var files: [String] = []
        if let draft { files += ["--draft-model", draft] }
        if let lora { files += ["--lora", lora] }
        return files
    }

    /// What `splash serve` takes to serve `model`, a Hugging Face ID or the path of model files on
    /// this Mac, with these options.
    func serveArguments(model: String, localName: String? = Self.localName) -> [String] {
        let source = model.hasPrefix("/")
            ? ["--model", Self.localID(model), "--model-dir", model] + localFiles
            : ["--model", model] + componentArguments
        var arguments = ["serve"] + source + ["--port", String(port), "--offline"]
        if let chatTemplate { arguments += ["--chat-template-file", chatTemplate] }
        for option in LaunchOption.all where option.flag != "--port" && option.applies(self) {
            arguments += option.arguments(values[option.flag])
        }
        // The name the API address gives other devices (`address`), which the server then accepts.
        if sharesNetwork, let localName, !LaunchOption.items(values["--allowed-host"] ?? "").contains(localName) {
            arguments += ["--allowed-host", localName]
        }
        return arguments
    }

    /// Whether the server listens on every network this Mac is on, for other devices too.
    var sharesNetwork: Bool { values["--host"] == "0.0.0.0" }

    /// This Mac's name on its local networks, as Bonjour gives it (`name.local`); nil where it has
    /// none.
    static var localName: String? {
        (SCDynamicStoreCopyLocalHostName(nil) as String?).map { "\($0.lowercased()).local" }
    }

    /// The address Copy API Address gives: this Mac's name on its networks while the server
    /// listens on them, where other devices reach it; the loopback address otherwise (`url`).
    func address(localName: String? = Self.localName) -> URL {
        guard sharesNetwork, let localName else { return url }
        return URL(string: "http://\(localName):\(port)")!
    }

    /// The ID the API reports for the model files at `path`: local/ and the file's or folder's name,
    /// made a repository name as the server takes one: each run of other characters than letters,
    /// digits and _ becomes one -, unless it is a single . or -; neither begins or ends the name, of
    /// at most 96 characters, nor does .git end it.
    static func localID(_ path: String) -> String {
        var name = URL(filePath: path).lastPathComponent
        if name.hasSuffix(".gguf") { name.removeLast(5) }
        name = name.replacing(/[^A-Za-z0-9_]{2,}|[^A-Za-z0-9_.\-]/, with: "-")
        let edges = CharacterSet(charactersIn: "-.")
        name = String(name.trimmingCharacters(in: edges).prefix(96)).trimmingCharacters(in: edges)
        name = name.replacing(/(\.git)+$/, with: "")
        return "local/" + (name.isEmpty ? "model" : name)
    }

    /// What the server's environment adds: the API key it asks for.
    var environment: [String: String] {
        apiKey.map { ["SPLASH_API_KEY": $0] } ?? [:]
    }

    /// The options a model of `family` starts with: those set but the ones it does not take
    /// (`ModelFamily.takes`), whose values stay kept for a model that does, and the ones set to
    /// the family's own default (`ModelFamily.standard`), which a start need not pass.
    func usable(by family: ModelFamily) -> ServeSettings {
        ServeSettings(values: values.filter { family.takes($0.key, $0.value) && family.standard($0.key) != $0.value },
                      apiKey: apiKey, projector: projector, draft: draft, lora: lora, chatTemplate: chatTemplate)
    }

    /// When a selection has no record, let serve prepare it unless the family can change
    /// what we pass. Thinking also depends on the model’s own template.
    func needsLocalPreparation(_ families: some Sequence<ModelFamily>) -> Bool {
        let unknown = ModelFamily.unknown.weights(quantizable: nil)
        return self[ModelFamily.effort] != nil || usable(by: unknown).values != values
            || families.contains { usable(by: $0).values != values }
    }

    /// These options with the ones a model of `family` can use, those the card shows, back at their
    /// defaults; values kept for the others stay, for a model that can use them, and the API key,
    /// which is no default's to replace.
    func defaults(for family: ModelFamily) -> ServeSettings {
        ServeSettings(values: values.filter { !family.uses($0.key) }, apiKey: apiKey)
    }

    /// Whether a model of `family` started with these options would start otherwise with `other`.
    func differs(from other: ServeSettings, model: String, family: ModelFamily) -> Bool {
        usable(by: family).serveArguments(model: model) != other.usable(by: family).serveArguments(model: model)
            || apiKey != other.apiKey
    }

    /// The server's address: it listens on the loopback address, alone or with every other one, and
    /// the app's chat and status requests and the coding agents go there.
    var url: URL { URL(string: "http://127.0.0.1:\(port)")! }

    /// A request to `path` on the server, with the API key it asks for.
    func request(_ path: String) -> URLRequest {
        var request = URLRequest(url: url.appending(path: path))
        if let apiKey { request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        return request
    }

    /// The memory limits the menu offers on a Mac with `memory` GB: below what it has.
    static func memoryLimits(memory: Int) -> [Int] {
        [8, 12, 16, 24, 32, 48, 64, 96, 128, 192, 256, 384].filter { $0 < memory }
    }
}

/// A `splash serve` option the Server screen offers: its flag, its words, its part of the screen,
/// and how its value is chosen. `all` holds every option `splash serve` takes but those the app
/// sets itself (`--model`, `--model-dir`, `--offline`), those of one model rather than every
/// start (`--revision`, `--draft-model`, `--draft-revision`, `--mmproj`, `--lora`, `--chat-template-file`)
/// and `--reasoning-effort` and `--ple-file-cache`, left to the command line. `--loop-adapter`
/// takes the adapters of Looped-Qwen4-35B-A3B's repository, which only Qwen4-35B-A3B runs and a
/// start fetches before the server starts offline (`Server`).
struct LaunchOption: Identifiable, Sendable {
    enum Section: String, CaseIterable {
        case main = "启动选项", memory = "内存", cache = "SSD 缓存"
        case inference = "推理", network = "网络与访问", api = "API 设置", requests = "请求处理"
    }

    enum Kind {
        /// On or off, the flag present or absent; `on` is whether the flag's presence is what
        /// the switch's words say.
        case toggle(on: Bool)
        /// One of `choices`, or, with `custom`, a value typed in; none is the server's default,
        /// named `standard`.
        case choice(standard: String, choices: [(value: String, title: String)], custom: Value?)
        /// A value typed in; with `list`, the option once for each value, split at commas.
        case text(Value, list: Bool)
        /// A folder picked.
        case folder
        /// The API key, typed in a field that hides it and kept apart (`ServeSettings.apiKey`).
        case secret
    }

    /// A value typed in: the words that ask for it, for a model of a family, and the value
    /// `splash serve` takes for a text, nil where it takes none.
    struct Value: Sendable {
        let prompt: String
        let message: @Sendable (ModelFamily) -> String
        let parse: @Sendable (String) -> String?
        /// A value as the field shows it.
        var text: @Sendable (String) -> String = { $0 }
        /// A value as the menu names it.
        var title: @Sendable (String) -> String = { $0 }

        init(prompt: String, message: @escaping @Sendable (ModelFamily) -> String, parse: @escaping @Sendable (String) -> String?,
             text: @escaping @Sendable (String) -> String = { $0 }, title: @escaping @Sendable (String) -> String = { $0 }) {
            self.prompt = prompt
            self.message = message
            self.parse = parse
            self.text = text
            self.title = title
        }

        /// One whose words are the same for every model.
        init(prompt: String, message: String, parse: @escaping @Sendable (String) -> String?,
             text: @escaping @Sendable (String) -> String = { $0 }, title: @escaping @Sendable (String) -> String = { $0 }) {
            self.init(prompt: prompt, message: { _ in message }, parse: parse, text: text, title: title)
        }
    }

    let flag: String
    let title: String
    let help: String
    let section: Section
    let kind: Kind
    /// What the option needs of the others to have effect; one that hasn't shows dimmed, a switch
    /// as off, says what it lacks, and doesn't reach the server.
    var requires: [Requirement] = []
    /// What to beware of with the options set as they are, if anything.
    var warning: @Sendable (ServeSettings) -> String? = { _ in nil }

    var id: String { flag }

    /// What an option needs of the others, in a sentence, and whether they have it.
    struct Requirement: Sendable {
        let reason: String
        let met: @Sendable (ServeSettings) -> Bool

        init(_ reason: String, met: @escaping @Sendable (ServeSettings) -> Bool) {
            self.reason = reason
            self.met = met
        }
    }

    /// What the option lacks to have effect with the others set as they are; nil while it has it.
    func lacks(_ settings: ServeSettings) -> String? {
        let reasons = requires.filter { !$0.met(settings) }.map(\.reason)
        return reasons.isEmpty ? nil : reasons.joined(separator: " ")
    }

    /// Whether the option has effect with the others set as they are.
    func applies(_ settings: ServeSettings) -> Bool {
        lacks(settings) == nil
    }

    /// What `splash serve` takes for `value`: the option, its value, or nothing.
    func arguments(_ value: String?) -> [String] {
        guard let value else { return [] }
        switch kind {
        case .toggle: return value == "true" ? [flag] : []
        case .text(_, list: true): return Self.items(value).flatMap { [flag, $0] }
        case .choice, .text, .folder: return [flag, value]
        case .secret: return []
        }
    }

    /// The choices its menu offers for a model of `family`: those its models take, but the one
    /// that is the family's default, which the menu's default item names (`standard(for:)`).
    func choices(for family: ModelFamily) -> [(value: String, title: String)] {
        guard case .choice(_, let choices, _) = kind else { return [] }
        // Thinking for a model whose efforts all render alike: its one other state.
        if flag == ModelFamily.effort, family.efforts() == [ModelFamily.thinkingOn], family.reasoning?.efforts.isEmpty == true {
            return [(ModelFamily.thinkingOn, "思考")]
        }
        // Thinking's efforts in the model's order.
        if flag == ModelFamily.effort, let efforts = family.efforts() {
            return efforts.compactMap { effort in choices.first { $0.value == effort } }
        }
        return choices.filter { family.takes(flag, $0.value) && $0.value != family.standard(flag) }
    }

    /// What its menu calls the default for a model of `family`: the choice that is the family's
    /// default, where the default is the family's, else its own name for it.
    func standard(for family: ModelFamily) -> String {
        guard case .choice(let standard, let choices, _) = kind else { return "" }
        // Thinking for a model that thinks unasked and whose efforts all render alike.
        if flag == ModelFamily.effort, let reasoning = family.reasoning, reasoning.efforts.isEmpty, reasoning.thinks != false {
            return "思考"
        }
        return choices.first { $0.value == family.standard(flag) }?.title ?? standard
    }

    /// Whether `value` is one this option takes: a choice, or a value typed in as its field shows it.
    func accepts(_ value: String) -> Bool {
        switch kind {
        case .toggle: value == "true"
        case .choice(_, let choices, let custom):
            choices.contains { $0.value == value } || custom.map { $0.parse($0.text(value)) == value } ?? false
        case .text(let custom, _): custom.parse(custom.text(value)) == value
        case .folder: value.hasPrefix("/")
        case .secret: false
        }
    }

    /// The values of a list typed in: split at commas and spaces.
    static func items(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init)
    }
}

/// What the models of one family make of the launch options, as the runtime reports it for each
/// family (`install/families.py`): the flags of the options none of them can use, which the Server
/// screen leaves out and a start doesn't pass, and the context they serve: their own window, and
/// the most past it, as far as YaRN stretches it; a longer context length set stays kept for a
/// model that serves it, and a start passes Auto. Every option is used by a family not known.
/// What a model's own chat template makes of the reasoning efforts, as its server reports it at
/// `/v1/models` and its installation records it: whether a request that sends none thinks, the
/// efforts the template renders differently (none where they all render alike), and the one it
/// renders for a request that sends none.
struct ModelReasoning: Decodable, Hashable, Sendable {
    var thinks: Bool?
    var efforts: [String] = []
    var standard: String?

    enum CodingKeys: String, CodingKey {
        case thinks, efforts, standard = "default"
    }
}

struct ModelFamily: Decodable, Equatable, Sendable {
    var unusable: Set<String> = []
    var contextTokens: Int?
    var maxContextTokens: Int?
    /// The repositories of the drafts the family named before its own, as `former_drafts`: an
    /// installation of one awaits the family's (`AppState.awaitingDraft`); nil for a family not known.
    var formerDrafts: [String]?
    /// Its models' default `--activations`; nil for a family not known, whose is the engine's, Auto.
    var activations: String?
    /// The sampling a request of its models gets where it names none, by setting (`temperature`,
    /// `top_p`, `top_k`): its publisher's; nil for a family not known.
    var sampling: [String: Double]?
    /// The `--kv-format` values its models take: int8 and bf16, and a format the family was trained
    /// with; nil for a family not known, whose models take int8 and bf16.
    var kvFormats: [String]?

    // Loop can trigger a download. Offer it only after identifying a compatible family.
    static let unknown = ModelFamily(unusable: ["--loop-adapter"])

    enum CodingKeys: String, CodingKey {
        case formerDrafts = "former_drafts"
        case unusable, contextTokens = "context_tokens", maxContextTokens = "max_context_tokens", activations, sampling
        case kvFormats = "kv_formats"
    }

    /// The model picked's reasoning, where its record says it (`thinking`); nil for a family alone.
    var reasoning: ModelReasoning?

    /// The option that sets how much a model thinks for requests that don't say.
    static let effort = "--default-reasoning-effort"
    /// The effort Thinking passes to turn on the thinking of a model whose efforts all render alike.
    static let thinkingOn = "medium"

    /// This family for a model whose chat template makes `reasoning` of the efforts.
    func thinking(_ reasoning: ModelReasoning?) -> ModelFamily {
        var family = self
        family.reasoning = reasoning
        return family
    }

    /// The value its models start with where the option `flag` is not set, for an option whose
    /// default is the family's or the model's: `--activations`, and Thinking where the model's
    /// template renders a request that sends no effort like one of its efforts, or doesn't think.
    /// nil for any other.
    func standard(_ flag: String) -> String? {
        if flag == "--activations" { return activations ?? "auto" }
        guard flag == Self.effort, let reasoning else { return nil }
        return reasoning.standard ?? (reasoning.thinks == false ? "none" : nil)
    }

    /// The efforts Thinking offers besides its default for the model picked, as its template
    /// renders them, in the Chat's order: each effort it renders differently from the most to the
    /// least, then No Thinking; or where they all render alike the one other state, thinking on or
    /// off. nil where its record doesn't say.
    func efforts() -> [String]? {
        guard let reasoning else { return nil }
        if reasoning.efforts.isEmpty { return [reasoning.thinks == false ? Self.thinkingOn : "none"] }
        return (reasoning.efforts.reversed() + ["none"]).filter { $0 != standard(Self.effort) }
    }

    /// Where the default stands among the choices of the option `flag`'s menu: first, but for
    /// Thinking of a model whose record says its efforts, where it stands in their order.
    func standardIndex(_ flag: String) -> Int {
        guard flag == Self.effort, let reasoning else { return 0 }
        if reasoning.efforts.isEmpty { return reasoning.thinks == false ? 1 : 0 }
        return (reasoning.efforts.reversed() + ["none"]).firstIndex { $0 == standard(flag) } ?? 0
    }

    /// This family for a model whose weights `--weights auto` loads otherwise or not (`quantizable`;
    /// nil where its record doesn't say, as before a start of 1.7.4 has assembled it, and for no
    /// model): only one with weights to load otherwise can use `--weights`.
    func weights(quantizable: Bool?) -> ModelFamily {
        var family = self
        if quantizable != true { family.unusable.insert("--weights") }
        return family
    }

    /// Whether its models can use the option `flag`.
    func uses(_ flag: String) -> Bool {
        !unusable.contains(flag)
    }

    /// Whether its models take `value` for the option `flag`: one they can use, and no refusal;
    /// for Thinking, an effort the model picked has (`efforts`), or its default.
    func takes(_ flag: String, _ value: String) -> Bool {
        guard uses(flag), refusal(flag, value) == nil else { return false }
        guard flag == Self.effort, let efforts = efforts() else { return true }
        return efforts.contains(value) || standard(flag) == value
    }

    /// Why its models don't take `value` for the option `flag`: a context length past the most
    /// they serve, or a KV format their family was not trained with; nil for any other.
    func refusal(_ flag: String, _ value: String) -> String? {
        if flag == "--kv-format" {
            guard !(kvFormats ?? ["int8", "bf16"]).contains(value) else { return nil }
            return "所选模型不是用这种 KV 缓存训练的；它将以 8 位启动。"
        }
        guard flag == "--max-context", let tokens = Int(value), let most = maxContextTokens, tokens > most else { return nil }
        return "所选模型最多提供 \(ContextLength.title(most))；它将以“自动”启动。"
    }

    /// What to beware of with `value` for the option `flag`, which its models take: a context
    /// length past their own window, which YaRN stretches; nil for any other.
    func caution(_ flag: String, _ value: String) -> String? {
        guard flag == "--max-context", let tokens = Int(value), let window = contextTokens, tokens > window,
              refusal(flag, value) == nil else { return nil }
        return ContextLength.yarn(window)
    }
}

extension LaunchOption {
    static let all: [LaunchOption] = main + memory + cache + inference + network + api + requests

    private static let main: [LaunchOption] = [
        LaunchOption(
            flag: "--max-context", title: "上下文长度",
            help: "模型能记住多少对话内容。“自动”会按这台 Mac 的内存适配。",
            section: .main,
            kind: .choice(standard: "自动", choices: ContextLength.lengths.map { (String($0), ContextLength.title($0)) },
                          custom: Value(prompt: "100K", message: ContextLength.message,
                                        parse: { ContextLength.parse($0).map(String.init) },
                                        text: { Int($0).map(ContextLength.text) ?? $0 },
                                        title: { Int($0).map(ContextLength.title) ?? $0 }))),
        LaunchOption(
            flag: "--max-memory", title: "内存上限",
            help: "模型最多可用的内存，为其他应用留出空间。“自动”给它这台 Mac 能给的量。",
            section: .main,
            kind: .choice(standard: "自动", choices: ServeSettings.memoryLimits(memory: Catalog.memory).map { ("\($0)G", "\($0) GB") },
                          custom: Value(prompt: "40", message: "GB 数，整数。这台 Mac 有 \(Catalog.memory) GB。",
                                        parse: { Int($0.trimmingCharacters(in: .whitespaces)).flatMap { $0 > 0 ? "\($0)G" : nil } },
                                        text: { String($0.dropLast()) }, title: { "\($0.dropLast()) GB" }))),
        LaunchOption(
            flag: "--max-concurrent-requests", title: "最大并发请求数",
            help: "同时可运行的请求数。上限越高占用内存越多，留给上下文的空间可能越少。",
            section: .main,
            kind: .choice(standard: "4", choices: [1, 2, 3, 5, 6, 7, 8].map { (String($0), String($0)) }, custom: nil)),
        LaunchOption(
            flag: "--gpu-share", title: "能耗模式",
            help: "“均衡”和“省电”会减少 GPU 时间以省电，但回复更慢。更改立即生效。",
            section: .main,
            kind: .choice(standard: "高性能", choices: GpuShare.presets, custom: nil)),
        LaunchOption(
            flag: "--idle-release", title: "空闲时释放内存",
            help: "模型空闲时会释放内存，下一条消息时重新加载。",
            section: .main,
            kind: .choice(standard: "10 分钟后",
                          choices: [("30m", "30 分钟后"), ("1h", "1 小时后"), ("off", "永不")],
                          custom: duration(message: "秒数，或带 s、m、h，例如 45m。"))),
        LaunchOption(
            flag: "--language-only", title: "仅文本",
            help: "不加载模型的视觉部分：占用更少，且会拒绝图片和 PDF。",
            section: .main, kind: .toggle(on: true)),
    ]

    /// The repository of the loop adapters the app offers (`--loop-adapter`).
    static let loopedQwen4 = "sliderforthewin/Looped-Qwen4-35B-A3B"

    private static let memory: [LaunchOption] = [
        LaunchOption(
            flag: "--weights", title: "权重",
            help: "“原始”按模型文件存储的方式加载每个权重。“自动”把模型的 BF16 和 F16 投影与头部以 8 位加载：内存约减半、回答更快，精度略有损失。",
            section: .memory, kind: .choice(standard: "原始", choices: [("auto", "自动")], custom: nil)),
        LaunchOption(
            flag: "--kv-format", title: "KV 缓存",
            help: "模型如何在内存中保存已读内容。16 位占两倍内存。4 位适用于以此训练的 Qwen4-35B-A3B，占用略过一半。",
            section: .memory,
            kind: .choice(standard: "8-bit", choices: [("bf16", "16-bit"), ("nvfp4", "4-bit")], custom: nil)),
        LaunchOption(
            flag: "--state-format", title: "活动状态精度",
            help: "进行中请求的循环状态精度。用 16 位可让内存占用减半。",
            section: .memory, kind: .choice(standard: "32-bit", choices: [("bf16", "16-bit")], custom: nil)),
        LaunchOption(
            flag: "--cached-states", title: "缓存状态精度",
            help: "保存在内存和 SSD 中的循环状态精度。“精确”保留活动状态的精度，最多占用 8 位的 3.25 倍空间。",
            section: .memory, kind: .choice(standard: "8-bit", choices: [("exact", "精确")], custom: nil)),
        LaunchOption(
            flag: "--expert-memory", title: "专家缓存",
            help: "保存在内存中的 MoE 专家权重；其余按需从 SSD 读取。“自动”给它们上下文剩下的空间。“全部”把每个专家都保存在内存中。",
            section: .memory, kind: .choice(standard: "自动", choices: [("off", "全部")], custom: size(example: "16G"))),
        LaunchOption(
            flag: "--ple-memory", title: "PLE 表",
            help: "Qwen3.8-Flash-Next 和 Qwen4-35B-A3B 的逐层 n-gram 嵌入表所用内存；其余从 SSD 读取。“全部”加载整张表：Qwen4-35B-A3B 的 4 位 GGUF 为 11.5 GB，Flash-Next 为 28.8 GB。",
            section: .memory, kind: .choice(standard: "自动", choices: [("off", "全部")], custom: size(example: "2G"))),
        LaunchOption(
            flag: "--sparse-kv-memory", title: "稀疏 KV 缓存",
            help: "Qwen3.8-Flash-Next 和 Qwen4-35B-A3B 从 SSD 读回的稀疏注意力 KV 块所用内存；不低于其下限。",
            section: .memory, kind: .choice(standard: "自动", choices: [], custom: size(example: "1200M")),
            requires: [ssdCache]),
    ]

    private static let cache: [LaunchOption] = [
        LaunchOption(
            flag: "--max-cache-disk", title: "大小",
            help: "SSD 上为早期提示预留的空间，让长对话无需重读即可继续。“自动”跟随剩余空间。",
            section: .cache,
            kind: .choice(standard: "自动", choices: [("0", "关"), ("16G", "16 GB"), ("32G", "32 GB"), ("64G", "64 GB")],
                          custom: size(example: "48G"))),
        LaunchOption(
            flag: "--max-cache-disk-writes", title: "每日写入预算",
            help: "此服务器平均每天可写入 SSD 缓存的量。预算初始为 25%，并持续补充。",
            section: .cache,
            kind: .choice(standard: "无上限", choices: [("100G", "100 GB"), ("200G", "200 GB"), ("500G", "500 GB")],
                          custom: size(example: "300G")),
            requires: [ssdCache]),
        LaunchOption(
            flag: "--cache-history-spacing", title: "检查点间隔",
            help: "设置早期轮次中检查点的间隔。间隔更短可加快编辑，但会向 SSD 写入更多数据。",
            section: .cache,
            kind: .choice(standard: "每 \(ContextLength.figure(HistorySpacing.standard)) 个 token",
                          choices: [HistorySpacing.floor, 16 * 1024].map {
                              (ContextLength.text($0), "每 \(ContextLength.figure($0)) 个 token")
                          },
                          custom: Value(prompt: "12K",
                                        message: "token 数，从 \(ContextLength.figure(HistorySpacing.floor)) 起，例如 12K。",
                                        parse: { ContextLength.parse($0).flatMap { $0 >= HistorySpacing.floor ? ContextLength.text($0) : nil } })),
            requires: [ssdCache]),
        LaunchOption(
            flag: "--persistent-cache", title: "停止后保留",
            help: "模型停止时保留 SSD 缓存，下次可复用。",
            section: .cache, kind: .toggle(on: true), requires: [ssdCache]),
        LaunchOption(
            flag: "--cache-dir", title: "文件夹",
            help: "选择持久 SSD 缓存的存放位置。",
            section: .cache, kind: .folder,
            requires: [Requirement("请开启“停止后保留”。") { $0["--persistent-cache"] == "true" }, ssdCache]),
    ]

    private static let inference: [LaunchOption] = [
        LaunchOption(
            flag: "--loop-adapter", title: "Loop",
            help: "每个 token 把 Qwen4 的中间层运行两遍或三遍。这会让回复变慢，首次使用会下载 24 MB 适配器。",
            section: .inference,
            kind: .choice(standard: "关",
                          choices: [("\(LaunchOption.loopedQwen4):mlx/default_t2", "2 遍"),
                                    ("\(LaunchOption.loopedQwen4):mlx/default_t3", "3 遍")],
                          custom: nil)),
        LaunchOption(
            flag: "--verify-rows", title: "优先可重复输出",
            help: "每一步都核验完整草稿。这会让回复变慢。缓存或负载变化仍可能影响输出。",
            section: .inference, kind: .choice(standard: "关", choices: [("all", "开")], custom: nil)),
        LaunchOption(
            flag: "--disable-ane", title: "长提示使用神经引擎",
            help: "在支持的模型上更快地读取长提示。",
            section: .inference, kind: .toggle(on: false)),
        LaunchOption(
            flag: "--recalibrate-ane", title: "重新校准神经引擎",
            help: "每次启动时重新测量神经引擎读取长提示的量，这会让启动更久。如果长提示读取比应有速度慢，请开启它、启动一次模型，然后再关掉。",
            section: .inference, kind: .toggle(on: true),
            requires: [Requirement("请开启“长提示使用神经引擎”。") { $0["--disable-ane"] != "true" }]),
        LaunchOption(
            flag: "--activations", title: "激活精度",
            help: "“自动”在 M5 及更新的 Mac 上对部分运算使用 8 位激活以提速。选择 16 位可避免这种精度损失。",
            section: .inference, kind: .choice(standard: "自动", choices: [("auto", "自动"), ("bf16", "16-bit")], custom: nil)),
    ]

    private static let network: [LaunchOption] = [
        LaunchOption(
            flag: "--port", title: "端口",
            help: "模型应答的位置，供聊天、编程智能体和其他应用使用。",
            section: .network,
            kind: .text(Value(prompt: String(ServeSettings.defaultPort), message: "",
                              parse: { Int($0).flatMap { (1...65535).contains($0) ? String($0) : nil } }), list: false)),
        LaunchOption(
            flag: "--host", title: "监听范围",
            help: "仅这台 Mac，或它所在的所有网络（供其他设备访问模型）。",
            section: .network,
            kind: .choice(standard: "仅这台 Mac", choices: [("0.0.0.0", "所有网络")], custom: nil),
            warning: { $0["--host"] != nil && $0.apiKey == nil
                ? "这些网络上的任何设备都可使用模型。设置 API 密钥可要求验证。" : nil }),
        LaunchOption(
            flag: "--allowed-host", title: "允许的主机名",
            help: "客户端可用来访问这台 Mac 的其他主机名，例如 DNS 名称。",
            section: .network,
            kind: .text(Value(prompt: "无", message: "", parse: { items($0).isEmpty ? nil : items($0).joined(separator: ", ") }),
                        list: true)),
        LaunchOption(
            flag: "--allowed-origin", title: "允许的网页来源",
            help: "允许从浏览器调用 API 的网页来源，例如 tauri://localhost。",
            section: .network,
            kind: .text(Value(prompt: "无", message: "", parse: { items($0).isEmpty ? nil : items($0).joined(separator: ", ") }),
                        list: true),
            warning: { $0["--allowed-origin"].map(items)?.contains("*") == true && $0.apiKey == nil
                ? "浏览器中打开的任何网站都可使用模型。设置 API 密钥可要求验证。" : nil }),
        LaunchOption(
            flag: "--api-key", title: "API 密钥",
            help: "除聊天页外每个请求都必须带的密钥。Splash 自己的聊天和编程智能体会发送它。",
            section: .network, kind: .secret),
        LaunchOption(
            flag: "--no-webui", title: "浏览器聊天页",
            help: "模型地址上的聊天页，供浏览器使用。",
            section: .network, kind: .toggle(on: false)),
    ]

    private static let api: [LaunchOption] = [
        LaunchOption(
            flag: "--default-reasoning-effort", title: "默认思考级别",
            help: "请求未指定思考级别时使用。聊天有自己的设置。",
            section: .api,
            kind: .choice(standard: "模型默认",
                          choices: [("none", "不思考"), ("minimal", "最少"), ("low", "低"), ("medium", "中"),
                                    ("high", "高"), ("xhigh", "极高"), ("max", "最高")], custom: nil)),
        LaunchOption(
            flag: "--thinking-token-budget", title: "思考 token 上限",
            help: "限制模型思考可用的 token 数，除非请求自带上限。",
            section: .api,
            kind: .choice(standard: "无上限", choices: [], custom: Value(prompt: "4096", message: "token 数，整数。",
                                                                          parse: whole))),
        LaunchOption(
            flag: "--thinking-end-text", title: "思考截断文本",
            help: "到达思考 token 上限时插入的文本。以 </think> 结尾，不要包含其他特殊 token。",
            section: .api,
            kind: .text(Value(prompt: "模型默认", message: "", parse: { $0.isEmpty ? nil : $0 }), list: false)),
        LaunchOption(
            flag: "--strict-thinking", title: "防止思考提前停止",
            help: "思考时忽略停止 token。选择“有工具可用时”则仅对允许工具调用的请求生效。输出上限仍然有效。",
            section: .api,
            kind: .choice(standard: "关", choices: [("auto", "有工具可用时"), ("on", "总是")], custom: nil)),
        LaunchOption(
            flag: "--served-model-name", title: "模型别名",
            help: "应用请求此模型时可用的其他名称。",
            section: .api,
            kind: .text(Value(prompt: "无", message: "", parse: { items($0).isEmpty ? nil : items($0).joined(separator: ", ") }),
                        list: true)),
        LaunchOption(
            flag: "--announce-served-name", title: "返回第一个别名",
            help: "在 API 响应中使用第一个别名，并在模型列表中排第一。",
            section: .api, kind: .toggle(on: true),
            requires: [Requirement("请先添加一个模型别名。") { $0["--served-model-name"] != nil }]),
        LaunchOption(
            flag: "--sampling-default", title: "采样默认值",
            help: "未设置采样参数的请求所用的采样；服务器页会为每项设置显示字段（`Sampling`）。",
            section: .api,
            kind: .text(Value(prompt: "temperature=0.7",
                              message: "名称=值 对，用逗号分隔，每个名称须为 \(samplingNames.formatted(.list(type: .or))) 之一；top_k 为整数。",
                              parse: { samplingDefaults($0) }), list: true)),
    ]

    private static let requests: [LaunchOption] = [
        LaunchOption(
            flag: "--request-timeout", title: "请求超时",
            help: "一个请求最多可等待和运行多久，超时后报错结束。",
            section: .requests,
            kind: .choice(standard: "无", choices: [("5m", "5 分钟"), ("30m", "30 分钟"), ("1h", "1 小时")],
                          custom: duration(message: "秒数，或带 s、m、h，例如 10m。"))),
        LaunchOption(
            flag: "--shutdown-timeout", title: "关停宽限期",
            help: "停止或切换模型时，正在运行的请求有多少时间收尾。等待中和新请求会被拒绝。",
            section: .requests,
            kind: .choice(standard: "5 秒", choices: [("0", "立即停止"), ("10", "10 秒"), ("15", "15 秒")],
                          custom: Value(prompt: "8", message: "秒数，0 到 15。", parse: { text in
                              let value = text.trimmingCharacters(in: .whitespaces)
                              return Double(value).map { (0...15).contains($0) } == true ? value : nil
                          }))),
        LaunchOption(
            flag: "--queue-size", title: "最大请求总数",
            help: "包括正在运行和等待中的请求，超出的请求会被拒绝。",
            section: .requests,
            kind: .choice(standard: "32", choices: [], custom: Value(prompt: "64", message: "整数。", parse: whole))),
        LaunchOption(
            flag: "--max-request-size", title: "请求大小",
            help: "最大的请求体，包括图片和 PDF。",
            section: .requests, kind: .choice(standard: "128 MB", choices: [], custom: size(example: "256M"))),
        LaunchOption(
            flag: "--max-image-pixels", title: "图片像素",
            help: "图片缩放到的最大像素数，65,536 到 4,194,304。",
            section: .requests,
            kind: .choice(standard: "4,194,304", choices: [], custom: Value(prompt: "1048576", message: "像素数，65,536 到 4,194,304。",
                                                                           parse: whole)),
            requires: [Requirement("关闭“仅文本”以启用视觉。") { !$0.textOnly }]),
        LaunchOption(
            flag: "--decode-share", title: "解码与预填充时间比",
            help: "设为 0.5 时，每花 1 秒处理新提示，允许 0.5 秒生成。设为 0 则一步一步交替进行。",
            section: .requests,
            kind: .choice(standard: "0.5", choices: [], custom: Value(prompt: "1", message: "0 或更大的数。",
                                                                     parse: { Double($0).flatMap { $0 >= 0 ? String($0) : nil } }))),
        LaunchOption(
            flag: "--allow-idle-sleep", title: "回答时保持 Mac 唤醒",
            help: "回答过程中 Mac 不会休眠；显示器仍可能休眠。",
            section: .requests, kind: .toggle(on: false)),
    ]

    /// What the options of the SSD cache need: the cache itself.
    private static let ssdCache = Requirement("选择大小以开启 SSD 缓存。") { $0["--max-cache-disk"] != "0" }

    /// A size typed in, as `splash serve` takes one: bytes, or a number with K, M or G.
    private static func size(example: String) -> Value {
        Value(prompt: example, message: "带 K、M 或 G 的大小，例如 \(example)。",
              parse: { text in
                  let value = text.trimmingCharacters(in: .whitespaces).uppercased().replacing(/\s+/, with: "")
                  return value.wholeMatch(of: /\d+(\.\d+)?[KMG]|\d+/) != nil ? value : nil
              },
              title: { $0.replacing(/([KMG])$/) { " \($0.1)B" } })
    }

    /// A time typed in, as `splash serve` takes one: seconds, or a number with s, m or h.
    private static func duration(message: String) -> Value {
        Value(prompt: "45m", message: message,
              parse: { text in
                  let value = text.trimmingCharacters(in: .whitespaces).lowercased()
                  return value.wholeMatch(of: /\d+[smh]?/) != nil ? value : nil
              })
    }

    /// The sampling settings server/serve_options.py's `parse_sampling_default` takes.
    private static let samplingNames = ["temperature", "top_p", "top_k", "presence_penalty", "frequency_penalty", "repetition_penalty", "min_p"]

    /// `text` as name=value pairs split at commas and spaces, each a sampling setting and a number,
    /// a whole one for top_k, as the server parses them, or nil for anything else. The server
    /// refuses a value out of a setting's range as it starts.
    private static let samplingDefaults: @Sendable (String) -> String? = { text in
        let pairs = items(text)
        let valid = pairs.allSatisfy { pair in
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, samplingNames.contains(String(parts[0])) else { return false }
            return parts[0] == "top_k" ? Int(parts[1]) != nil : Double(parts[1]) != nil
        }
        return !pairs.isEmpty && valid ? pairs.joined(separator: ", ") : nil
    }

    private static let whole: @Sendable (String) -> String? = { Int($0.trimmingCharacters(in: .whitespaces)).flatMap { $0 > 0 ? String($0) : nil } }
}

/// The sampling settings of `--sampling-default`, which the Server page shows a field each: what a
/// request that names none gets. They are kept as the option keeps them, name=value pairs split
/// at commas, so that what 1.7.3's one field kept reads into the fields.
enum Sampling {
    struct Setting: Identifiable, Sendable {
        let name: String
        let title: String
        let help: String
        /// The value that leaves the model's choice as it is, which a family that publishes none has.
        let neutral: String
        /// What the server takes for it, as its refusal says, and whether a number is that.
        let message: String
        let accepts: @Sendable (Double) -> Bool
        var id: String { name }
    }

    /// Those shown first, whose defaults a model's family publishes.
    static let main = [
        Setting(name: "temperature", title: "温度", help: "模型选词的自由程度：0 总是选最可能的词，数值越高变化越多。",
                neutral: "1", message: "0 到 2 的数。", accepts: { 0...2 ~= $0 }),
        Setting(name: "top_p", title: "Top P", help: "只在合计占此概率比例的最可能词中挑选。",
                neutral: "1", message: "大于 0、最大 1 的数。", accepts: { $0 > 0 && $0 <= 1 }),
        Setting(name: "top_k", title: "Top K", help: "只在这么多个最可能词中挑选；0 表示无上限。",
                neutral: "0", message: "整数，0 表示无上限。", accepts: { $0 >= -1 && $0 == $0.rounded() }),
    ]
    /// The others, under More sampling options.
    static let more = [
        Setting(name: "presence_penalty", title: "存在惩罚", help: "降低已用过的词的可能性，不论用了多少次。",
                neutral: "0", message: "-2 到 2 的数。", accepts: { -2...2 ~= $0 }),
        Setting(name: "frequency_penalty", title: "频率惩罚", help: "词用得越频繁，可能性降得越多。",
                neutral: "0", message: "-2 到 2 的数。", accepts: { -2...2 ~= $0 }),
        Setting(name: "repetition_penalty", title: "重复惩罚", help: "除以对话中已出现词的可能性；1 表示不改变。",
                neutral: "1", message: "大于 0 的数。", accepts: { $0 > 0 }),
        Setting(name: "min_p", title: "Min P", help: "丢弃可能性低于最可能词此比例的词。",
                neutral: "0", message: "0 到 1 的数。", accepts: { 0...1 ~= $0 }),
    ]

    /// The settings kept in `stored`, the option's value, by name.
    static func values(_ stored: String?) -> [String: String] {
        var values: [String: String] = [:]
        for pair in LaunchOption.items(stored ?? "") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2 { values[String(parts[0])] = String(parts[1]) }
        }
        return values
    }

    /// `values` as the option keeps them, in the settings' order; nil for none.
    static func stored(_ values: [String: String]) -> String? {
        let pairs = (main + more).compactMap { setting in values[setting.name].map { "\(setting.name)=\($0)" } }
        return pairs.isEmpty ? nil : pairs.joined(separator: ", ")
    }

    /// `text` as `setting` takes it: a number in its range, a whole one for top_k, as the server
    /// reads it; nil for anything else.
    static func parse(_ setting: Setting, _ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard let number = Double(text), number.isFinite, setting.accepts(number) else { return nil }
        return setting.name == "top_k" ? Int(exactly: number).map(String.init) : text
    }

    /// What `setting`'s empty field shows for a model of `family`: the value its requests get, its
    /// family's published one or the neutral one; Off for no top_k limit; for a family not known,
    /// that the model's default applies.
    static func placeholder(_ setting: Setting, _ family: ModelFamily) -> String {
        guard main.contains(where: { $0.name == setting.name }) else { return setting.neutral }
        guard let value = family.sampling?[setting.name] else { return "模型默认" }
        if setting.name == "top_k", value <= 0 { return "关" }
        return Int(exactly: value).map(String.init) ?? String(value)
    }
}

/// How much of the time the model may keep the GPU busy, in percent (`--gpu-share`), which the
/// model running takes at once (`Server.share`). High Performance uses 100 by default. The
/// lowest preset matches LEAST_GPU_SHARE_PERCENT in the server.
enum GpuShare {
    static let least = 50
    static let presets = [(value: "75", title: "均衡"), (value: String(least), title: "省电")]
}

/// How far apart, in tokens, the SSD cache writes a conversation's earlier turns
/// (`--cache-history-spacing`): `splash serve`'s default and floor, serve_options.py's
/// DEFAULT_CACHE_HISTORY_SPACING and MIN_CACHE_HISTORY_SPACING, which a test holds these to
/// (ServeSettingsTests), and dev/tests/server/test_serve_options.py those to the engine's.
enum HistorySpacing {
    static let standard = 8192
    static let floor = 4096
}

/// How long a model's context may grow, in tokens, as `--max-context` takes it; the server fits
/// it to memory on Auto.
enum ContextLength {
    /// The lengths the menu offers besides Auto and one typed in, those the model picked serves
    /// (`LaunchOption.choices`): 1M tokens where YaRN stretches its window that far.
    static let lengths = [16, 32, 64, 128, 256].map { $0 * 1024 } + [1_000_000]

    /// A length as the menu names it: 32K tokens, 1M tokens, 100,000 tokens.
    static func title(_ tokens: Int) -> String {
        "\(figure(tokens)) 个 token"
    }

    /// A length in short: 32K, 1M, 100,000.
    static func figure(_ tokens: Int) -> String {
        tokens % 1024 == 0 || tokens % 1_000_000 == 0 ? text(tokens) : tokens.formatted()
    }

    /// A length as it is typed, which `parse` reads back: 32K, 1M, 100000.
    static func text(_ tokens: Int) -> String {
        if tokens % 1_000_000 == 0 { return "\(tokens / 1_000_000)M" }
        if tokens % 1024 == 0 { return "\(tokens / 1024)K" }
        return String(tokens)
    }

    /// What the sheet that asks for a length says, for a model of `family`: the most it serves,
    /// and whether YaRN stretches its own window that far.
    static let message: @Sendable (ModelFamily) -> String = { family in
        let units = "token 数，K 表示 1024，M 表示一百万"
        guard let window = family.contextTokens, let most = family.maxContextTokens else {
            return "\(units)，例如 100K 或 1M。\(yarn(nil))"
        }
        guard most > window else { return "\(units)，例如 100K；最多 \(figure(window))，即模型自身窗口。" }
        return "\(units)，例如 100K 或 1M；最多 \(figure(most))。\(yarn(window))"
    }

    /// What a length past a model's own window `window`, which YaRN stretches, costs: one sentence,
    /// the window named where it is known.
    static func yarn(_ window: Int?) -> String {
        "超过模型自身窗口\(window.map { ", \(figure($0))," } ?? "")，它会用 YaRN 拉伸窗口，这会改变每个长度下的回答。"
    }

    /// The most context `splash serve` takes, its MAX_CONTEXT_TOKENS, which a test holds this
    /// to (ServeSettingsTests); dev/tests/install/test_families.py holds that to the most any
    /// family serves.
    static let ceiling = 1_048_576

    /// A length typed as `--max-context` takes it: a token count, with K for 1024 tokens or M for
    /// a million, up to `ceiling`; nil for anything else.
    static func parse(_ text: String) -> Int? {
        guard let match = text.trimmingCharacters(in: .whitespaces).uppercased().wholeMatch(of: /(\d{1,9})\s*([KM]?)/),
              let count = Int(match.1), count > 0
        else { return nil }
        let tokens = count * (match.2 == "K" ? 1024 : match.2 == "M" ? 1_000_000 : 1)
        return tokens <= ceiling ? tokens : nil
    }
}

/// Where the API key is kept: an item of the login Keychain.
struct Keychain: Sendable {
    /// The app's own.
    static let app = Keychain(service: "Splash")

    let service: String
    var account = "API 密钥"

    /// Why the Keychain didn't read or keep the key.
    struct Failure: LocalizedError {
        let status: OSStatus
        var errorDescription: String? { SecCopyErrorMessageString(status, nil) as String? ?? "钥匙串错误 \(status)。" }
    }

    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }

    /// The key kept, or nil for none; throws when the Keychain doesn't give it, as when access to it
    /// is denied.
    func read() throws -> String? {
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 } as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw Failure(status: status) }
        return String(decoding: data, as: UTF8.self)
    }

    /// Keeps `key` in place of the one kept; nil or empty removes it.
    func write(_ key: String?) throws {
        var status: OSStatus
        if let key, !key.isEmpty {
            let data: [CFString: Any] = [kSecValueData: Data(key.utf8)]
            status = SecItemUpdate(query as CFDictionary, data as CFDictionary)
            if status == errSecItemNotFound { status = SecItemAdd(query.merging(data) { $1 } as CFDictionary, nil) }
        } else {
            status = SecItemDelete(query as CFDictionary)
            if status == errSecItemNotFound { status = errSecSuccess }
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }
}
