// ProactiveDialogue.swift
// Experimental
//
// もこりんからの問いかけ（実験モード）。2026-11-25。
//
// 流れ: 検知（端末内）→ 頻度の上限の確認 → 状況に応じた質問を選ぶ（端末内のひな形）→ 本人の答え（ボタン・自由入力）
//       → 答えを決められた分類に変える → v2 の再計算（活動を加える・基準を取り直す・不確かさを広げる）
// - 外部 AI は使わない（計測から分かったことを外へ送らないため）。言い回しを作る仕組みは ProactiveQuestionWriter で差し替えられる
// - 自由入力の本文は保存しない。分類だけを記録する
// - 無視・「答えない」・「今日は話しかけない」ができる。無視が続いたら間隔を延ばす

import Foundation

// MARK: - 状況（端末内で分類名まで抽象化したもの）

/// 予定の分類（カレンダーの題名から端末内で分類する。題名そのものは持たない）
nonisolated enum EventCategory: String, Codable, CaseIterable, Sendable {
    case interviewExam = "interview_exam", presentation, meeting, sports, social, other

    var label: String {
        switch self {
        case .interviewExam: return "面接・試験"
        case .presentation: return "発表"
        case .meeting: return "大事な打ち合わせ"
        case .sports: return "試合"
        case .social: return "人と会う予定"
        case .other: return "予定"
        }
    }
}

nonisolated struct CalendarSignal: Equatable, Sendable {
    var category: EventCategory
    var startsInMinutes: Int
    /// 予定の会場が、本人が登録した場所・今いる場所と一致するか（分からなければ nil）
    var atKnownPlace: Bool?
}

/// 場所の分類（座標は持たない）
nonisolated enum PlaceKind: String, Codable, CaseIterable, Sendable {
    case home, school, work, eventVenue = "event_venue", unfamiliar, unknown
}

nonisolated struct PlaceSignal: Equatable, Sendable {
    var kind: PlaceKind
    /// 着いてからの分（分からなければ nil）
    var arrivedMinutesAgo: Int?
}

/// 問いかけを選ぶための状況（すべて端末内の値）
nonisolated struct ProactiveContext: Equatable, Sendable {
    var situation: SituationKind?
    var mainCause: WorryCause?
    var recentActivity: ActivityKind?
    var upcomingEvent: CalendarSignal?
    var place: PlaceSignal?
    /// その状況で強い緊張になりやすい（長期の傾向。PersonalTendencySummary.isOftenStrong）
    var oftenStrongInSituation: Bool = false
    var hour: Int = 12

    static let empty = ProactiveContext()
}

// MARK: - きっかけ・質問・答え

nonisolated enum ProactiveTrigger: String, Codable, Sendable {
    /// 体の動きでは説明できない心拍の急な上昇
    case suddenRise = "sudden_rise"
    /// 運動のあと、落ち着いてきたころ（運動中の緊張を確かめる）
    case postExercise = "post_exercise"
    /// 予定の前（カレンダー。接続は将来）
    case upcomingEvent = "upcoming_event"
    /// 場所に着いた（位置情報。接続は将来）
    case arrival
}

nonisolated enum ProactiveAnswer: Equatable, Sendable, Hashable {
    case moved(ActivityKind)
    case tense
    case eventWorry
    case caffeine
    case q0(AcuteTensionChoice)
    case nothing
    case decline

    var id: String {
        switch self {
        case .moved(let k): return "moved_\(k.rawValue)"
        case .tense: return "tense"
        case .eventWorry: return "event_worry"
        case .caffeine: return "caffeine"
        case .q0(let c): return "q0_\(c.rawValue)"
        case .nothing: return "nothing"
        case .decline: return "decline"
        }
    }

    var label: String {
        switch self {
        case .moved(let k): return k.label
        case .tense: return "ドキッとした・緊張してきた"
        case .eventWorry: return "予定のことが気になってきた"
        case .caffeine: return "コーヒーなどを飲んだ"
        case .q0(let c): return c.label
        case .nothing: return "とくに何もない"
        case .decline: return "答えない"
        }
    }

    /// 緊張の強さを聞き直す答えか
    var needsTensionFollowUp: Bool { self == .tense || self == .eventWorry }
}

nonisolated struct ProactivePrompt: Equatable, Identifiable, Sendable {
    var id = UUID()
    var trigger: ProactiveTrigger
    var questionID: String
    var text: String
    var choices: [ProactiveAnswer]
    var allowsFreeText: Bool = true
    var detectedAt: Date
    /// 2 段目（緊張の強さの 3 択）か
    var isTensionFollowUp: Bool = false
}

// MARK: - 頻度の決まり

nonisolated struct ProactivePolicy: Equatable, Sendable {
    /// 次に話しかけるまでの最短の間隔（秒）。仮値（邪魔にならない程度として置いた。答えた割合で見直す）
    var minInterval: TimeInterval = 300
    /// 1 回の計測での上限
    var maxPerSession = 3
    /// 1 日の上限
    var maxPerDay = 8
    /// 無視・拒否が続いたら間隔を何倍にするか
    var backoffMultiplier: Double = 2
    /// 急な上昇とみなす量の下限（bpm）。仮値
    var riseFloorBPM: Double = 8
    /// 本人の落ち着いているときのばらつきが分かるまでの既定（bpm）。仮値
    var riseDefaultBPM: Double = 10
    /// ばらつきの何倍を急な上昇とみなすか。仮値
    var riseSigmaMultiple: Double = 3
    /// 上昇をみる時間（秒）
    var riseWindow: TimeInterval = 60
    /// 運動の終わりから、落ち着いたか尋ねるまで（秒）。仮値（τ_off の 2〜3 倍）
    var postExerciseDelay: TimeInterval = 150
    /// 答えを待つ時間（秒）。過ぎたら「無視」として閉じる
    var answerTimeout: TimeInterval = 90

    static let provisional = ProactivePolicy()
}

// MARK: - 検知

/// R̄（体の動きでは説明できない心拍の 30 秒平均）の動きから、急な上昇を見つける。端末内だけ
nonisolated struct SuddenRiseDetector: Sendable {
    var policy: ProactivePolicy
    private(set) var series: [(t: Date, r: Double)] = []
    /// 落ち着いているときの 60 秒の変化（ばらつきの推定用）
    private(set) var calmDeltas: [Double] = []

    init(policy: ProactivePolicy = .provisional) { self.policy = policy }

    /// 今の基準（bpm）。落ち着いているときの変化が 10 件以上あれば 3σ（下限あり）、なければ既定
    var thresholdBPM: Double {
        guard calmDeltas.count >= 10 else { return policy.riseDefaultBPM }
        let mean = calmDeltas.reduce(0, +) / Double(calmDeltas.count)
        let sd = (calmDeltas.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(calmDeltas.count - 1)).squareRoot()
        return max(policy.riseFloorBPM, policy.riseSigmaMultiple * sd)
    }

    /// v2 の結果を 1 件加え、急な上昇なら上昇の量（bpm）を返す。体の動きの影響があるとき・推定できないときは見ない
    mutating func add(residual: Double?, physicalBPM: Double, status: AcuteV2Status, at t: Date) -> Double? {
        guard status == .live, let r = residual else { return nil }
        series.append((t, r))
        series = series.filter { t.timeIntervalSince($0.t) <= policy.riseWindow * 3 }
        let window = series.filter { t.timeIntervalSince($0.t) <= policy.riseWindow }
        guard let oldest = window.first, t.timeIntervalSince(oldest.t) >= policy.riseWindow * 0.5,
              let minR = window.map(\.r).min() else { return nil }
        let rise = r - minR
        if physicalBPM < 3, let prev = series.first(where: { t.timeIntervalSince($0.t) <= policy.riseWindow + 5 && t.timeIntervalSince($0.t) >= policy.riseWindow - 5 }) {
            let d = r - prev.r
            if abs(d) < thresholdBPM { calmDeltas.append(d); calmDeltas = Array(calmDeltas.suffix(200)) }
        }
        return rise >= thresholdBPM ? rise : nil
    }

    mutating func reset() { series = [] }
}

/// 頻度の管理（1 回の計測・1 日・無視の連続）
nonisolated struct ProactiveRateLimiter: Sendable {
    var policy: ProactivePolicy
    private(set) var askedAt: [Date] = []
    private(set) var sessionCount = 0
    private(set) var consecutiveIgnored = 0
    private(set) var mutedForSession = false

    init(policy: ProactivePolicy = .provisional) { self.policy = policy }

    var currentInterval: TimeInterval {
        policy.minInterval * pow(policy.backoffMultiplier, Double(min(consecutiveIgnored / 2, 3)))
    }

    func canAsk(at now: Date) -> Bool {
        guard !mutedForSession, sessionCount < policy.maxPerSession else { return false }
        let today = askedAt.filter { Calendar.current.isDate($0, inSameDayAs: now) }
        guard today.count < policy.maxPerDay else { return false }
        if let last = askedAt.last, now.timeIntervalSince(last) < currentInterval { return false }
        return true
    }

    mutating func recordAsked(at now: Date) { askedAt.append(now); sessionCount += 1; askedAt = Array(askedAt.suffix(50)) }
    mutating func recordAnswered() { consecutiveIgnored = 0 }
    mutating func recordIgnoredOrDeclined() { consecutiveIgnored += 1 }
    mutating func muteForSession() { mutedForSession = true }
    mutating func newSession() { sessionCount = 0; mutedForSession = false }
}

// MARK: - 質問を選ぶ（状況に応じて変える）

/// 質問の言い回しを作る（端末内のひな形。将来、端末内の AI に差し替えられるようにする）
nonisolated protocol ProactiveQuestionWriter: Sendable {
    func prompt(for trigger: ProactiveTrigger, context: ProactiveContext, avoiding lastQuestionID: String?, at: Date) -> ProactivePrompt
}

nonisolated struct TemplateQuestionWriter: ProactiveQuestionWriter {
    func prompt(for trigger: ProactiveTrigger, context c: ProactiveContext, avoiding last: String?, at now: Date) -> ProactivePrompt {
        let moves: [ProactiveAnswer] = [.moved(.walking), .moved(.stairs), .moved(.running)]
        var candidates: [(id: String, text: String, choices: [ProactiveAnswer])] = []
        switch trigger {
        case .suddenRise:
            if let e = c.upcomingEvent, e.startsInMinutes <= 60 {
                candidates.append(("rise_event", "\(e.category.label)まであと\(e.startsInMinutes)分くらいだね。心拍が急に上がったみたい。予定のことが気になってきた？",
                                   [.eventWorry, .tense] + moves.prefix(2) + [.nothing, .decline]))
            }
            if c.oftenStrongInSituation, let s = c.situation {
                candidates.append(("rise_tendency", "\(s.label)の前は、これまでも緊張が強めになることがあったね。今はどんな感じ？",
                                   [.tense, .eventWorry] + moves.prefix(2) + [.nothing, .decline]))
            }
            if c.mainCause == .speaking {
                candidates.append(("rise_speaking", "心拍が急に上がったみたい。うまく話せるか、気になってきた？",
                                   [.tense] + moves + [.caffeine, .nothing, .decline]))
            }
            if c.place?.kind == .unfamiliar || c.place?.kind == .eventVenue {
                candidates.append(("rise_place", "着いたばかりの場所かな。心拍が少し上がったみたい。急いで来た？それとも緊張してきた？",
                                   moves + [.tense, .nothing, .decline]))
            }
            if c.hour < 10 {
                candidates.append(("rise_morning", "朝から心拍が急に上がったみたい。急いで動いた？コーヒーを飲んだ？それとも緊張？",
                                   moves.prefix(2) + [.caffeine, .tense, .nothing, .decline]))
            }
            candidates.append(("rise_default", "心拍が急に上がったみたい。何かあった？", moves + [.tense, .caffeine, .nothing, .decline]))
            candidates.append(("rise_default2", "いま、少し心拍が上がったね。体を動かした？それとも気持ちのほう？", moves + [.tense, .nothing, .decline]))
        case .postExercise:
            let tensions = AcuteTensionChoice.allCases.map { ProactiveAnswer.q0($0) }
            if let a = c.recentActivity, a != .unknownExercise {
                candidates.append(("post_known", "\(a.label)あと、体は少し落ち着いてきたかな。気持ちのほうの緊張はどれくらい？", tensions + [.decline]))
            }
            candidates.append(("post_default", "動いたあと、少し落ち着いてきたかな。気持ちのほうの緊張はどれくらい？", tensions + [.decline]))
        case .upcomingEvent:
            let label = c.upcomingEvent?.category.label ?? "予定"
            candidates.append(("event_soon", "もうすぐ\(label)だね。いまの緊張はどれくらい？", AcuteTensionChoice.allCases.map { .q0($0) } + [.decline]))
        case .arrival:
            candidates.append(("arrival", "着いたね。いまの緊張はどれくらい？", AcuteTensionChoice.allCases.map { .q0($0) } + [.decline]))
        }
        // 同じ質問が続かないようにする（候補が 1 つならそのまま）
        let pick = candidates.first(where: { $0.id != last }) ?? candidates[0]
        return ProactivePrompt(trigger: trigger, questionID: pick.id, text: pick.text, choices: pick.choices,
                               detectedAt: now, isTensionFollowUp: trigger != .suddenRise)
    }

    /// 2 段目: 緊張の強さを 3 択で聞き直す（1223 の STEP 3.5 と同じ言葉）
    static func tensionFollowUp(after p: ProactivePrompt, at now: Date) -> ProactivePrompt {
        ProactivePrompt(trigger: p.trigger, questionID: "\(p.questionID)_tension",
                        text: "教えてくれてありがとう。いま、どのくらい緊張やストレスを感じている？",
                        choices: AcuteTensionChoice.allCases.map { .q0($0) } + [.decline], detectedAt: now, isTensionFollowUp: true)
    }
}

// MARK: - 自由入力の理解（端末内）

/// 自由入力を決められた答えに変える（端末内のキーワード。本文は保存しない）。分からなければ nil
nonisolated enum ProactiveFreeTextInterpreter {
    static func interpret(_ text: String, followUp: Bool) -> ProactiveAnswer? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        func has(_ words: [String]) -> Bool { words.contains { t.contains($0) } }
        if has(["答えたくない", "言いたくない", "話したくない", "ほっといて", "放っておいて"]) { return .decline }
        if followUp {
            if has(["とても", "すごく", "かなり", "めっちゃ", "強く", "やばい"]) { return .q0(.strong) }
            if has(["少し", "ちょっと", "すこし", "あまり"]) { return .q0(.slight) }
            if has(["ある程度", "それなり", "まあまあ", "そこそこ", "普通"]) { return .q0(.moderate) }
            return nil
        }
        if has(["走", "ランニング", "ジョギング", "ダッシュ"]) { return .moved(.running) }
        if has(["階段"]) { return .moved(.stairs) }
        if has(["自転車", "チャリ"]) { return .moved(.cycling) }
        if has(["急いで歩", "早歩き", "小走り"]) { return .moved(.briskWalking) }
        if has(["歩い", "歩き", "移動"]) { return .moved(.walking) }
        if has(["コーヒー", "カフェイン", "エナジードリンク", "紅茶", "緑茶"]) { return .caffeine }
        if has(["面接", "発表", "試験", "テスト", "予定", "本番"]) { return .eventWorry }
        if has(["緊張", "ドキ", "不安", "焦", "こわ", "怖", "びっくり", "驚"]) { return .tense }
        if has(["なんでもない", "何でもない", "別に", "特に", "とくに", "大丈夫"]) { return .nothing }
        return nil
    }
}

// MARK: - カレンダー・位置情報の接続口（今回は接続しない）

/// 予定の情報を渡す接続口。実装は端末内で題名を分類し、題名そのものは外へ出さない
nonisolated protocol CalendarContextProviding: Sendable {
    var isAuthorized: Bool { get }
    func upcoming(within minutes: Int, now: Date) -> [CalendarSignal]
}

/// 場所の情報を渡す接続口。実装は登録地点の判定だけに座標を使い、座標は保存・送信しない
nonisolated protocol LocationContextProviding: Sendable {
    var isAuthorized: Bool { get }
    func currentPlace(now: Date) -> PlaceSignal?
}

/// 未接続（既定）。許可を求めず、何も返さない
nonisolated struct DisconnectedCalendarProvider: CalendarContextProviding {
    var isAuthorized: Bool { false }
    func upcoming(within minutes: Int, now: Date) -> [CalendarSignal] { [] }
}

nonisolated struct DisconnectedLocationProvider: LocationContextProviding {
    var isAuthorized: Bool { false }
    func currentPlace(now: Date) -> PlaceSignal? { nil }
}

/// 予定の題名の分類（端末内のキーワード。EventKit を接続したときに使う。題名は分類したら捨てる）
nonisolated enum EventTitleClassifier {
    static func classify(_ title: String) -> EventCategory {
        func has(_ w: [String]) -> Bool { w.contains { title.localizedCaseInsensitiveContains($0) } }
        if has(["面接", "試験", "テスト", "面談", "選考", "interview", "exam"]) { return .interviewExam }
        if has(["発表", "プレゼン", "スピーチ", "登壇", "presentation"]) { return .presentation }
        if has(["会議", "打ち合わせ", "ミーティング", "MTG", "meeting"]) { return .meeting }
        if has(["試合", "大会", "練習試合", "game", "match"]) { return .sports }
        if has(["飲み会", "食事", "デート", "会う", "パーティ"]) { return .social }
        return .other
    }
}
