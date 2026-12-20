#if targetEnvironment(simulator)
import SwiftUI

/// 同屏检查图标的深浅色与小尺寸图心，使用正式界面的同一套路径。
struct InkSymbolGallery: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    Text("墨间 · 图标").font(.title3.bold())
                    Spacer()
                    Text("\(InkSymbol.allCases.count) 枚　32 / 16 pt")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 9) {
                    ForEach(InkSymbol.allCases, id: \.self) { symbol in
                        VStack(spacing: 3) {
                            HStack(spacing: 0) {
                                column(symbol, scheme: .light)
                                column(symbol, scheme: .dark)
                            }
                            .clipShape(.rect(cornerRadius: 10))
                            Text(symbol.previewTitle).font(.caption2.weight(.medium))
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("ink.symbol.\(symbol.rawValue)")
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private func column(_ symbol: InkSymbol, scheme: ColorScheme) -> some View {
        VStack(spacing: 4) {
            InkBadge(symbol: symbol)
            InkBadge(symbol: symbol, size: 16)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .background(scheme == .dark ? Color(white: 0.09) : Color.white)
        .environment(\.colorScheme, scheme)
    }
}

private extension InkSymbol {
    var previewTitle: String {
        switch self {
        case .design: "设计"
        case .laboratory: "实验"
        case .math: "数学"
        case .language: "语言"
        case .computing: "计算机"
        case .physics: "物理"
        case .sport: "体育"
        case .music: "音乐"
        case .literature: "文学"
        case .economics: "经管"
        case .engineering: "工程"
        case .medicine: "医学"
        case .art: "艺术"
        case .law: "法律"
        case .history: "历史"
        case .course: "通用课程"
        case .biology: "生物"
        case .geography: "地理"
        case .psychology: "心理"
        case .architecture: "建筑"
        case .exam: "考试"
        case .task: "待办"
        case .milestone: "纪念日"
        case .love: "恋爱日"
        case .birthday: "生日"
        case .countdown: "倒数日"
        case .enrollment: "入学"
        case .graduation: "毕业"
        case .classroom: "教室"
        case .moved: "换教室"
        case .done: "完成"
        case .free: "休息"
        }
    }
}
#endif
