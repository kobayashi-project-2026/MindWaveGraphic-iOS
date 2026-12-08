// CheckInQuestionnaire.swift
// Mokorin
//
// 測定前の状況確認（ne241033-znt fda5271 の ContextCalibrationView の質問・選択肢・順番・もこりんの言葉）を、
// アプリ共通の会話の記録（MokorinCheckIn / MokorinSessionMemory）につなぐモデル。2026-11-24 統合。
//
// - 質問の順番は 1033 の画面のまま: STEP 1（睡眠・活動・体調）→ STEP 2（予定・気持ち・気がかり）→ STEP 3（サポート）
// - 1223（ne241223-rgb e60c8d4）の STEP 3.5「今、どのくらい緊張やストレスを感じている？」の 3 択を、
//   1223 の決まり（気持ちの質問のあとに必ず聞く）どおり STEP 2 の「気持ち」の直後に置く。Q0 は 3 択の値のまま（変換しない）
// - 回答は MokorinCheckIn に入れ、改善方法の推薦・ホームの計測（急性緊張スコアの Q0）・AI 相談・結果の説明へ引き継ぐ
// - 自由入力・音声は端末内で読み取り（CheckInExtractor）、すでに答えた質問は聞き直さない。訂正（最新の発言を優先）も反映する。
//   STEP 3.5 は 1223 の決まりどおり、3 択の言葉と完全に一致するときだけ受け付ける（数値や曖昧な言葉から Q0 を作らない）
// - 深刻な体の症状の言葉では質問・推薦を止めて相談を案内する（外部 AI へは送らない）
// - 外部 AI は使わない（通信・課金なし）。AI との相談は AI 相談画面で、この記録を引き継いで行う
//
// 画面（SwiftUI）から独立させ、テストできるようにしている。

import Foundation

nonisolated struct CheckInQuestion: Equatable, Sendable {
    let slot: CheckInSlot
    /// 画面の STEP（1〜3）
    let step: Int
    let prompt: String
    /// 画面に表示する言葉（1033 の画面の文言）
    let labels: [String]
    /// 記録する値（labels と同じ順番）
    let options: [CheckInOption]
    /// 選んだあとのもこりんの言葉（labels と同じ順番）
    let responses: [String]
}

nonisolated struct CheckInQuestionnaire: Equatable, Sendable {

    // MARK: - 質問（1033 の文言。STEP 3.5 は 1223 の文言）

    static let questions: [CheckInQuestion] = [
        CheckInQuestion(
            slot: .sleep, step: 1,
            prompt: "こんにちは！今日もおつかれさま！\nまずは身体の状態から…昨日はどのくらい眠れた？",
            labels: ["3時間未満", "3〜5時間", "5〜7時間", "7〜9時間", "9時間以上", "あまり覚えていない"],
            options: [.sleep(.under3), .sleep(.h3to5), .sleep(.h5to7), .sleep(.h7to9), .sleep(.over9), .sleep(.unknown)],
            responses: [
                "そっか、かなり睡眠時間が少なかったんだね。今日は疲れを感じやすいかもしれないね。",
                "少し睡眠が足りなかったかもしれないね。今日は無理しすぎないようにしよう！",
                "なるほど！睡眠時間はそのくらいだったんだね。",
                "しっかり眠れたんだね！",
                "結構長く眠れたんだね！",
                "そっか、正確には覚えていないんだね！大丈夫だよ。"
            ]),
        CheckInQuestion(
            slot: .activity, step: 1,
            prompt: "今日はどのくらい体を動かしたかな？",
            labels: ["ランニングや運動をした", "散歩など軽く体を動かした", "普段通りに生活した", "ほとんど動いていない"],
            options: [.activity(.exercised), .activity(.light), .activity(.usual), .activity(.little)],
            responses: [
                "おお！今日は体を動かしたんだね！運動した後って体の状態も変わるよね。",
                "少し体を動かしたんだね！いいね！",
                "なるほど！今日はいつも通りの一日だったんだね。",
                "そっか、今日はゆっくり過ごしていたんだね！"
            ]),
        CheckInQuestion(
            slot: .condition, step: 1,
            prompt: "今の体調はどうかな？無理せず教えてね。",
            labels: ["元気！", "少し疲れている", "かなり疲れている", "体がだるい", "体調が悪い"],
            options: [.condition(.energetic), .condition(.slightlyTired), .condition(.veryTired), .condition(.sluggish), .condition(.unwell)],
            responses: [
                "いいね！今日は調子がよさそうだね！",
                "少し疲れがあるんだね。今の体調も大切にしながら進めていこう！",
                "結構疲れがたまっているんだね。無理せず自分のペースでいこうね。",
                "体がだるいんだね。少し休める時間があるといいね。",
                "そっか、体調がよくないんだね。まずは体を大切にしてね。無理に何かを試さなくても大丈夫だよ。"
            ]),
        CheckInQuestion(
            slot: .situation, step: 2,
            prompt: "身体の状態を教えてくれてありがとう！\n次は今の状況について…これからどんな予定がある？",
            labels: ["面接・就職活動", "学校の発表・プレゼン", "人と会う予定", "大切な予定がある", "特に決まっていない"],
            options: [.situation(.interviewExam), .situation(.presentation), .situation(.communication), .situation(.importantEvent), .situation(.other)],
            responses: [
                "面接や就職活動があるんだね！大切な場面だから、少し緊張することもあるよね。",
                "発表やプレゼンがあるんだね！伝えたいことを落ち着いて話せるように準備しよう！",
                "誰かと会う予定があるんだね！どんな気持ちでいるのか、もう少し聞かせてね。",
                "大切な予定があるんだね。自分のペースで過ごせるように一緒に考えよう！",
                "そっか！特に決まっていなくても大丈夫だよ。今の気持ちを大切にしようね。"
            ]),
        CheckInQuestion(
            slot: .emotion, step: 2,
            prompt: "その予定について、今どんな気持ち？",
            labels: ["楽しみ！", "少し緊張している", "かなり不安", "楽しみだけど不安もある", "よく分からない"],
            options: [.emotion(.excited), .emotion(.tense), .emotion(.anxious), .emotion(.mixed), .emotion(.unsure)],
            responses: [
                "楽しみにしているんだね！その気持ちを大切にしていこう！",
                "少し緊張しているんだね。自然なことだから大丈夫だよ。",
                "かなり不安なんだね。無理に前向きにならなくてもいいよ。ゆっくり整理していこう。",
                "楽しみな気持ちと不安な気持ち、両方あるんだね。どちらも大切な気持ちだよ。",
                "自分でも気持ちが分からないことってあるよね。一緒に見つけていこう！"
            ]),
        // STEP 3.5（ne241223-rgb e60c8d4）。質問文・選択肢・Q0 は 1223 の定義（CheckInSlot.tension / AcuteTensionChoice）をそのまま使う
        CheckInQuestion(
            slot: .tension, step: 2,
            prompt: CheckInSlot.tension.question,
            labels: AcuteTensionChoice.allCases.map(\.label),
            options: AcuteTensionChoice.allCases.map { .acuteTension($0) },
            responses: AcuteTensionChoice.allCases.map { _ in "教えてくれてありがとう。計測を始めるときの基準にするね。" }),
        CheckInQuestion(
            slot: .cause, step: 2,
            prompt: "今、一番気になっていることは何かな？",
            labels: ["失敗しそうで不安", "うまく話せるか心配", "周りの目が気になる", "結果が気になる", "理由は分からない", "特にない"],
            options: [.cause(.failure), .cause(.speaking), .cause(.othersView), .cause(.outcome), .cause(.unknown), .cause(.nothing)],
            responses: [
                "失敗することが気になっているんだね。失敗だけでなく、できていることにも目を向けてみよう！",
                "うまく話せるか心配なんだね。完璧に話そうとしなくても大丈夫だよ。",
                "周りの目が気になるんだね。自分が伝えたいことを大切にしてみよう。",
                "結果が気になるんだね。今できることに少しずつ集中していこう！",
                "理由が分からない不安もあるよね。まずは気持ちをそのまま受け止めてみよう。",
                "今は特に気になることはないんだね！いい状態で過ごせるといいね。"
            ]),
        CheckInQuestion(
            slot: .support, step: 3,
            prompt: "今の自分に合いそうなサポートを選んでね！\n下の欄から直接話しかけてくれても大丈夫だよ。",
            labels: ["深呼吸でリラックスする", "不安な気持ちを整理する", "気分転換をする", "自分に自信をつける"],
            options: [.support(.calmDown), .support(.organize), .support(.refresh), .support(.confidence)],
            responses: [
                "ゆっくり息を吸って、ゆっくり吐いてみよう。呼吸に意識を向けることで、少し落ち着く時間をつくろう。",
                "今感じている不安を一つずつ整理してみよう。何が気になっているのか、言葉にするだけでも大丈夫だよ。",
                "パズルや少し体を動かすことで、いったん気持ちを切り替えてみよう。",
                "これまで頑張ってきたことや、自分ができていることを思い出してみよう。自分の良いところにも目を向けてみてね。"
            ]),
    ]

    static let stepTitles = [1: "身体の状態", 2: "今の状況", 3: "サポート選択"]

    // MARK: - 状態

    private(set) var checkIn = MokorinCheckIn()
    /// 今の質問の位置（questions.count = すべて終わった）
    private(set) var index = 0
    /// 深刻な症状の言葉があった（質問と推薦を止める）
    private(set) var safetyStop = false
    /// 自由入力・音声で話した内容（端末内。40 文字までの予定のメモに使う）
    private(set) var freeTexts: [String] = []
    private(set) var mentionedFatigue = false

    init() {}

    /// 前の状況確認の続きから（6 時間以内の記録）。まだ答えていない質問（例: STEP 3.5）があればそこから、
    /// すべて答えてあれば最初から（前の答えが選ばれた状態で、変えたいところだけ選び直せる）
    init(resuming previous: MokorinCheckIn) {
        checkIn = previous
        // 前回 STEP 3.5 をとばしていても、計測には Q0 が必要なので開き直したときはもう一度たずねる（答えないこともできる）
        if previous.acuteQ0 == nil { checkIn.declined.remove(.tension) }
        checkIn.asked = Self.questions.map(\.slot).filter { previous.asked.contains($0) || isAnswered($0) }
        index = Self.questions.firstIndex { !isAnswered($0.slot) } ?? 0
    }

    var current: CheckInQuestion? {
        guard !safetyStop, Self.questions.indices.contains(index) else { return nil }
        return Self.questions[index]
    }

    var isFinished: Bool { current == nil }

    var currentStep: Int { current?.step ?? 3 }

    /// 今の STEP の中で何問目か・全何問か（進行バー）
    var progressInStep: (position: Int, total: Int) {
        let step = currentStep
        let inStep = Self.questions.filter { $0.step == step }
        guard let cur = current, let pos = inStep.firstIndex(of: cur) else { return (inStep.count, inStep.count) }
        return (pos + 1, inStep.count)
    }

    /// 選んである答え（戻ったときに表示する）
    func selectedIndex(for question: CheckInQuestion) -> Int? {
        question.options.firstIndex { isChosen($0) }
    }

    private func isChosen(_ option: CheckInOption) -> Bool {
        switch option {
        case .sleep(let v): return checkIn.sleep?.value == v
        case .activity(let v): return checkIn.activity?.value == v
        case .condition(let v): return checkIn.condition?.value == v
        case .situation(let v): return checkIn.situation?.value == v
        case .timing(let v): return checkIn.timing?.value == v
        case .emotion(let v): return checkIn.emotion?.value == v
        case .tension(let v): return checkIn.tension?.value == v
        case .acuteTension(let v): return checkIn.acuteQ0 != nil && checkIn.acuteTension?.value == v
        case .cause(let v): return checkIn.causes?.value.contains(v) == true
        case .body(let v): return checkIn.body?.value.contains(v) == true
        case .support(let v): return checkIn.support?.value == v
        }
    }

    // MARK: - 回答

    /// 今の質問に選択肢で答える。返り値はもこりんの言葉（答えられなかったときは nil）
    @discardableResult
    mutating func answer(optionAt i: Int, now: Date = Date()) -> String? {
        guard let q = current, q.options.indices.contains(i) else { return nil }
        record(q.options[i], now: now)
        if !checkIn.asked.contains(q.slot) { checkIn.asked.append(q.slot) }
        return q.responses[i]
    }

    /// 次の質問へ。自由入力・音声ですでに答えが分かった（まだ画面で聞いていない）質問は飛ばす＝同じことを聞き直さない。
    /// 戻って選び直したときは、1033 の画面と同じく次の質問を 1 つずつ表示する（前の答えが選ばれた状態）
    mutating func advance() {
        guard current != nil else { return }
        index += 1
        skipAlreadyKnown()
    }

    private mutating func skipAlreadyKnown() {
        while let q = current, isAnswered(q.slot), !checkIn.asked.contains(q.slot) { index += 1 }
    }

    /// 今の質問をとばす（答えない）。STEP 3.5 をとばすと Q0 はないまま（1223 の決まり: 欠損のまま）
    mutating func skipCurrent() {
        guard let q = current else { return }
        checkIn.declined.insert(q.slot)
        if q.slot == .tension { checkIn.acuteTension = nil }
        if !checkIn.asked.contains(q.slot) { checkIn.asked.append(q.slot) }
        index += 1
        skipAlreadyKnown()
    }

    /// 一つ前の質問へ（その答えは残し、選び直すと上書きする）
    mutating func goBack() {
        guard index > 0 else { return }
        index -= 1
        safetyStop = false
    }

    #if DEBUG
    /// シミュレーター検証用（DEBUG のみ）: 指定した質問まで、各質問の最初の選択肢で答えた状態にする
    mutating func debugAnswerFirstOptions(until slot: CheckInSlot) {
        while let q = current, q.slot != slot { answer(optionAt: 0); advance() }
    }
    #endif

    /// すべての質問を終えたことにする（「スキップ」）。答えた内容は残す
    mutating func finishNow() { index = Self.questions.count }

    /// 本人が答えた（選択肢・今の質問への返事・答えない）か。会話からの推定（.inferred）は回答済みにしない（2026-11-25）
    func isAnswered(_ slot: CheckInSlot) -> Bool {
        if checkIn.declined.contains(slot) { return true }
        switch slot {
        case .tension: return checkIn.acuteQ0 != nil
        default: return checkIn.isKnown(slot) && source(of: slot) == .user
        }
    }

    /// 項目の値の出どころ（本人 / 推定）。値がなければ nil
    func source(of slot: CheckInSlot) -> CheckInSource? {
        switch slot {
        case .sleep: return checkIn.sleep?.source
        case .activity: return checkIn.activity?.source
        case .condition: return checkIn.condition?.source
        case .situation: return checkIn.situation?.source
        case .timing: return checkIn.timing?.source
        case .emotion: return checkIn.emotion?.source
        case .tension: return checkIn.acuteTension?.source
        case .cause: return checkIn.causes?.source
        case .body: return checkIn.body?.source
        case .support: return checkIn.support?.source
        }
    }

    /// 本人が答えた内容だけ（推定は除く）。外部 AI に「回答済み」として伝えるときに使う
    var confirmedCheckIn: MokorinCheckIn {
        var c = checkIn
        if c.sleep?.source == .inferred { c.sleep = nil }
        if c.activity?.source == .inferred { c.activity = nil }
        if c.condition?.source == .inferred { c.condition = nil }
        if c.situation?.source == .inferred { c.situation = nil }
        if c.timing?.source == .inferred { c.timing = nil }
        if c.emotion?.source == .inferred { c.emotion = nil }
        if c.causes?.source == .inferred { c.causes = nil }
        if c.body?.source == .inferred { c.body = nil }
        if c.support?.source == .inferred { c.support = nil }
        return c
    }

    /// 今の質問に、会話から推定した値が選ばれた状態で表示されているか（本人がタップして確定する）
    var currentHasInferredSuggestion: Bool {
        guard let slot = current?.slot, slot != .tension else { return false }
        return checkIn.isKnown(slot) && source(of: slot) == .inferred
    }

    private mutating func record(_ option: CheckInOption, now: Date) {
        func v<T>(_ x: T) -> CheckInValue<T> { CheckInValue(value: x, source: .user, updatedAt: now, confidence: 1) }
        switch option {
        case .sleep(let x): checkIn.sleep = v(x)
        case .activity(let x): checkIn.activity = v(x)
        case .condition(let x): checkIn.condition = v(x)
        case .situation(let x): checkIn.situation = v(x)
        case .timing(let x): checkIn.timing = v(x)
        case .emotion(let x): checkIn.emotion = v(x)
        case .tension(let x): checkIn.tension = v(x)
        case .acuteTension(let x): checkIn.applyAcuteTension(x, at: now)
        case .cause(let x): checkIn.causes = v([x])  // 1033 の画面は 1 つ選ぶ
        case .body(let x): checkIn.body = v([x])
        case .support(let x): checkIn.support = v(x)
        }
        if let slot = option.slot { checkIn.declined.remove(slot) }
    }

    // MARK: - 自由入力・音声

    /// 外部 AI に送ってよい発言か（深刻な症状の言葉・STEP 3.5 の質問中は端末内だけで扱う）
    func canAskAI(about raw: String) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return !text.isEmpty && !safetyStop && current != nil && current?.slot != .tension
            && !MokorinAdviceEngine.mentionsSeriousSymptom(text)
    }

    /// 自由入力・音声の発言を読み取る。返り値はもこりんの言葉。
    /// 今の質問の答えが含まれていれば記録して次の質問へ進む（advance 済み）。
    /// ai: 外部 AI が同じ発言から読み取った内容と返答（アプリの型で検証してから使う。緊張の強さは使わない）
    mutating func consult(_ raw: String, ai: (checkIn: ContextAssistCheckInResultDTO?, reply: String)? = nil,
                          now: Date = Date()) -> (reply: String, answeredCurrent: Bool) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return ("", false) }
        freeTexts.append(text)
        if MokorinAdviceEngine.mentionsFatigue(text) { mentionedFatigue = true }
        if MokorinAdviceEngine.mentionsSeriousSymptom(text) {
            safetyStop = true
            return (MokorinAdviceEngine.seekHelpMessage, false)
        }
        let asked = current?.slot
        // STEP 3.5: 3 択の言葉と完全に一致したときだけ（1223 の決まり）
        if asked == .tension {
            if let choice = AcuteTensionChoice.allCases.first(where: { $0.label == text }) {
                checkIn.applyAcuteTension(choice, at: now)
                advance()
                return ("教えてくれてありがとう。計測を始めるときの基準にするね。", true)
            }
            if CheckInExtractor.extract(text, asked: .tension).declined.contains(.tension) {
                skipCurrent()
                return ("わかった、この質問はとばすね。", true)
            }
            return ("下の3つから、いちばん近いものを選んでね。答えたくないときは「この質問はとばす」でも大丈夫だよ。", false)
        }
        var e = CheckInExtractor.extract(text, asked: asked)
        if var aiCheckIn = ai?.checkIn {
            // 「分からない」系の値は、本人がそう言ったときだけ使う（2026-11-25 の実通信で「あまり眠れなかった」→ 覚えていない と読まれた）
            let saysUnknown = ["覚えて", "わから", "分から", "わかんない", "不明"].contains { text.contains($0) }
            if !saysUnknown {
                if aiCheckIn.sleep == SleepAmount.unknown.rawValue { aiCheckIn.sleep = nil }
                if aiCheckIn.emotion == FeelingKind.unsure.rawValue { aiCheckIn.emotion = nil }
                aiCheckIn.causes = aiCheckIn.causes?.filter { $0 != WorryCause.unknown.rawValue }
                aiCheckIn.bodySignals = aiCheckIn.bodySignals?.filter { $0 != BodySignal.unsure.rawValue }
            }
            // AI の読み取り（列挙値のみ）を優先し、端末内の抽出で補う
            e = aiCheckIn.merged(over: e)
        }
        // はっきりしない推定（tentative）は回答として記録しない（勝手に回答済みにしない。選択肢で答えてもらう）
        for slot in e.tentative {
            switch slot {
            case .sleep: e.sleep = nil
            case .activity: e.activity = nil
            case .condition: e.condition = nil
            case .situation: e.situation = nil
            case .timing: e.timing = nil
            case .emotion: e.emotion = nil
            case .tension: e.tension = nil
            case .cause: e.causes = []
            case .body: e.body = []
            case .support: e.support = nil
            }
        }
        e.tension = nil  // 旧 0〜100 の数値・AI の推定は記録しない（1223 の STEP 3.5 の 3 択だけを使う）
        if e.situationNote != nil { checkIn.situationNote = e.situationNote }
        // 本人の発言と推定を区別する（2026-11-25）:
        // - 今の質問への答え・すでに尋ねた質問の言い直し → 本人の回答（.user）
        // - まだ尋ねていない質問について話した内容 → 推定（.inferred）。その質問では選ばれた状態で表示し、本人がタップして確定する
        let alreadyAsked = Set(checkIn.asked).union(asked.map { [$0] } ?? [])
        let changedUser = checkIn.apply(Self.keeping(e, slots: alreadyAsked), source: .user, at: now)
        let changedInferred = checkIn.apply(Self.keeping(e, slots: Set(CheckInSlot.allCases).subtracting(alreadyAsked)), source: .inferred, at: now)
        let changed = changedUser.union(changedInferred)
        let aiReply = ai?.reply.trimmingCharacters(in: .whitespacesAndNewlines)
        let turn = freeTexts.count
        if let asked, changedUser.contains(asked) {
            advance()
            return ((aiReply?.isEmpty == false ? aiReply! : Self.pick(["教えてくれてありがとう！", "うん、受け取ったよ。", "わかった、ありがとう！"], turn)), true)
        }
        if let aiReply, !aiReply.isEmpty { return (aiReply, false) }
        if !changed.isEmpty {
            return (Self.pick(["ありがとう。その話は、あとの質問で選んでおくね。", "うん、覚えておくね。あとで確かめさせてね。"], turn), false)
        }
        return (Self.pick(["話してくれてありがとう。よかったら下の選択肢からも選んでね。", "そっか。いちばん近いものを下から選んでみてね。"], turn), false)
    }

    private static func pick(_ options: [String], _ i: Int) -> String { options[i % options.count] }

    /// 指定した項目だけを残した抽出
    private static func keeping(_ e: CheckInExtraction, slots: Set<CheckInSlot>) -> CheckInExtraction {
        var r = CheckInExtraction()
        if slots.contains(.sleep) { r.sleep = e.sleep }
        if slots.contains(.activity) { r.activity = e.activity }
        if slots.contains(.condition) { r.condition = e.condition }
        if slots.contains(.situation) { r.situation = e.situation; r.situationNote = e.situationNote }
        if slots.contains(.timing) { r.timing = e.timing }
        if slots.contains(.emotion) { r.emotion = e.emotion }
        if slots.contains(.cause) { r.causes = e.causes }
        if slots.contains(.body) { r.body = e.body }
        if slots.contains(.support) { r.support = e.support }
        r.declined = e.declined.intersection(slots)
        r.tentative = e.tentative.intersection(slots)
        return r
    }


    // MARK: - 引き継ぎ

    /// 改善方法の推薦・ホームの計測・AI 相談・結果の説明へ渡す記録
    func sessionMemory(base: MeasurementContext, now: Date = Date()) -> MokorinSessionMemory {
        let ctx = measurementContext(base: base)
        let tension: SubjectiveTension? = checkIn.effectiveTension.map { $0 < 10 ? .calm : ($0 < 62 ? .slight : .high) }
        let note = checkIn.situationNote ?? freeTexts.last.flatMap(MokorinSessionMemory.clippedNote)
        return MokorinSessionMemory(tension: tension, scene: ctx.scene, conditions: ctx.conditions,
                                    situationNote: note,
                                    mentionedFatigue: mentionedFatigue || checkIn.condition?.value.isTired == true,
                                    declinedMeasurement: false, capturedAt: now, checkIn: checkIn)
    }

    /// 測定の場面・体の状態（1033 の画面と同じ対応: 面接・発表 → 面接、人と会う・大切な予定 → 大事な予定、ほか → 安静）
    func measurementContext(base: MeasurementContext) -> MeasurementContext {
        var ctx = base
        switch checkIn.situation?.value {
        case .interviewExam?, .presentation?: ctx.scene = .interview
        case .communication?, .importantEvent?: ctx.scene = .important
        case .restless?, .other?: ctx.scene = .calm
        case nil: break
        }
        var conds = Set<BodyCondition>()
        if checkIn.sleep?.value.isShort == true { conds.insert(.sleepLack) }
        if checkIn.activity?.value == .exercised { conds.insert(.running) }
        if checkIn.activity?.value == .light { conds.insert(.stairs) }
        ctx.conditions = conds.isEmpty ? [.none] : conds
        return ctx
    }
}

extension CheckInOption {
    /// 選択肢がどの質問の答えか
    nonisolated var slot: CheckInSlot? {
        switch self {
        case .sleep: return .sleep
        case .activity: return .activity
        case .condition: return .condition
        case .situation: return .situation
        case .timing: return .timing
        case .emotion: return .emotion
        case .tension, .acuteTension: return .tension
        case .cause: return .cause
        case .body: return .body
        case .support: return .support
        }
    }
}
