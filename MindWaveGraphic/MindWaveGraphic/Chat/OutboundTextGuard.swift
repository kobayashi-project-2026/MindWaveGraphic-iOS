// OutboundTextGuard.swift
// Chat
//
// 外部 AI へ送る前の自由入力の保護（2026-11-24 追加・2026-11-25 再監査で拡張）。
// サーバー server/src/privacy.ts と同じ規則で、サーバーでも再度行う。
// 伏せるもの: 健康の数値・病名や服薬など医療の言葉・メール・電話番号・URL・郵便番号・住所・年齢・人名（〇〇さん等）・具体的な施設名。
// 気持ちの言葉（「ドキドキする」など）は会話の理解に必要なので残す。画面に表示する文章は変えない（送る文章だけ）。
// これだけで安全とはしない: 計測値は送らない・深刻な症状の言葉は送らない・送信は本人の同意があるときだけ、と組み合わせる。

import Foundation

nonisolated enum OutboundTextGuard {

    private static let healthTerms = "(心拍数?|脈拍?|脈|HRV|SDNN|RMSSD|血圧|上の血圧|下の血圧|体温|熱|酸素|SpO2|血中酸素|血糖値?|体重|スコア|緊張度|ストレス値)"
    private static let units = "(bpm|BPM|拍|回/分|mmHg|ｍｍHg|ms|ミリ秒|℃|度|%|％|kg|キロ|mg/dL|点)"
    /// 病名・服薬・通院など（サーバーの MEDICAL_TERMS と同じ）
    static let medicalTerms = [
        "うつ病", "鬱病", "抑うつ", "適応障害", "パニック障害", "不安障害", "社交不安障害", "強迫性障害", "発達障害", "ADHD", "ASD", "自閉症",
        "双極性障害", "統合失調症", "PTSD", "摂食障害", "睡眠障害", "不眠症", "てんかん", "心臓病", "不整脈", "高血圧", "糖尿病", "喘息",
        "抗うつ薬", "抗不安薬", "睡眠薬", "精神安定剤", "安定剤", "処方薬", "服薬", "通院", "入院", "精神科", "心療内科", "カウンセリング", "診断",
    ]
    private static let notNames = ["お母", "お父", "母", "父", "お兄", "お姉", "兄", "姉", "皆", "みな", "みんな", "店員", "面接官", "先輩", "後輩",
                                   "お客", "お医者", "看護師", "相手", "もこりん", "友達", "家族", "担任", "主治医", "医者", "上司", "同僚",
                                   "部長", "課長", "社長", "店長", "面接", "試験官", "神"]

    /// 伏せた文章と、伏せた箇所の数
    static func redact(_ text: String) -> (text: String, redactions: Int) {
        var s = text
        var count = 0
        /// 正規表現で置き換える（transform が nil を返したらそのまま）
        func replace(_ pattern: String, _ transform: ([String]) -> String?) {
            guard let re = try? NSRegularExpression(pattern: pattern) else { return }
            let ns = s as NSString
            var result = ""
            var last = 0
            for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                let groups = (0..<m.numberOfRanges).map { i -> String in
                    let r = m.range(at: i)
                    return r.location == NSNotFound ? "" : ns.substring(with: r)
                }
                result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                if let out = transform(groups) { result += out; count += 1 } else { result += groups[0] }
                last = m.range.location + m.range.length
            }
            result += ns.substring(from: last)
            s = result
        }
        replace("https?://\\S+") { _ in "[URL]" }
        replace("[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}") { _ in "[メール]" }
        replace("〒?\\s?\\d{3}-\\d{4}") { _ in "[郵便番号]" }
        replace("(?:\\+81[- ]?|0)\\d{1,4}-\\d{1,4}-\\d{3,4}|(?<![\\d-])0\\d{9,10}(?![\\d-])") { _ in "[電話番号]" }
        replace("(東京都|北海道|(?:京都|大阪)府|[一-龥]{2,3}県)[一-龥ぁ-んァ-ヶ]{1,8}?[市区町村郡]") { _ in "[住所]" }
        replace("[0-9０-９]{1,3}\\s*(歳|才)") { _ in "[年齢]" }
        replace("\(healthTerms)([はがをも：:= ]*(?:約|およそ)?)[0-9０-９.．/／]+(\\s*\(units))?") { g in "\(g[1])\(g[2])[数値]" }
        replace("[0-9０-９]+(?:[.．][0-9０-９]+)?\\s*(bpm|BPM|拍|mmHg|ｍｍHg|ms|ミリ秒|℃|mg/dL)") { g in "[数値]\(g[1])" }
        for term in medicalTerms.sorted(by: { $0.count > $1.count }) {
            replace(NSRegularExpression.escapedPattern(for: term)) { _ in "[健康情報]" }
        }
        replace("([一-龥ァ-ヶA-Za-z]{1,10})(病院|クリニック|医院|診療所|大学|高校|高等学校|中学校?|小学校|専門学校|株式会社|会社|銀行|商事|工業)") { g in
            ["この", "その", "あの", "どの"].contains(g[1]) ? nil : "[施設名]\(g[2])"
        }
        // 人名は漢字・カタカナ・英字の続き（ひらがなの名前は文の続きと区別できないため対象外）
        replace("([一-龥ァ-ヶA-Za-z]{1,6})(さん|くん|君|ちゃん|先生|様)") { g in
            notNames.contains(where: { g[1].hasSuffix($0) }) ? nil : "[人名]\(g[2])"
        }
        return (s, count)
    }
}
