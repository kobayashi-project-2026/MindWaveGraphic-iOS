// OutboundTextGuard.swift
// Chat
//
// 外部 AI へ送る前の自由入力の保護（2026-11-24 追加。サーバー server/src/privacy.ts と同じ規則で、サーバーでも再度行う）。
// - 健康に関する数値（心拍・HRV・血圧・体温・酸素・スコアなど）の数値を伏せる（「心拍が[数値]」）
// - メールアドレス・電話番号を伏せる
// - 深刻な症状の言葉は、そもそも外部へ送らない（呼び出し側が MokorinAdviceEngine.mentionsSeriousSymptom で判定）
// 気持ちの言葉（「ドキドキする」など）は会話の理解に必要なので残す。画面に表示する文章は変えない（送る文章だけ）。

import Foundation

nonisolated enum OutboundTextGuard {

    private static let healthTerms = "(心拍数?|脈拍?|脈|HRV|SDNN|RMSSD|血圧|上の血圧|下の血圧|体温|熱|酸素|SpO2|血中酸素|血糖値?|体重|スコア|緊張度|ストレス値)"
    private static let units = "(bpm|BPM|拍|回/分|mmHg|ｍｍHg|ms|ミリ秒|℃|度|%|％|kg|キロ|mg/dL|点)"

    /// 伏せた文章と、伏せた箇所の数
    static func redact(_ text: String) -> (text: String, redactions: Int) {
        var s = text
        var count = 0
        func replace(_ pattern: String, _ template: String) {
            guard let re = try? NSRegularExpression(pattern: pattern) else { return }
            let range = NSRange(s.startIndex..., in: s)
            count += re.numberOfMatches(in: s, range: range)
            s = re.stringByReplacingMatches(in: s, range: range, withTemplate: template)
        }
        replace("[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}", "[メール]")
        replace("(?:\\+81[- ]?|0)\\d{1,4}-\\d{1,4}-\\d{3,4}|(?<![\\d-])0\\d{9,10}(?![\\d-])", "[電話番号]")
        replace("\(healthTerms)([はがをも：:= ]*(?:約|およそ)?)[0-9０-９.．/／]+(\\s*\(units))?", "$1$2[数値]")
        replace("[0-9０-９]+(?:[.．][0-9０-９]+)?\\s*(bpm|BPM|拍|mmHg|ｍｍHg|ms|ミリ秒|℃|mg/dL)", "[数値]$1")
        return (s, count)
    }
}
