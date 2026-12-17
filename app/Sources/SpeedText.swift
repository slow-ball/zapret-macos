import Foundation

/// 6,8 in Russian, 6.8 in English
func megabytes(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(1))) }

/// 850 КБ/с, 6,8 МБ/с
func speedText(_ kbps: Int) -> String {
    kbps < 1000 ? L("\(kbps) КБ/с") : L("\(megabytes(Double(kbps) / 1024)) МБ/с")
}
