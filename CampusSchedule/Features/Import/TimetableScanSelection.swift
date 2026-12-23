import SwiftUI

struct TimetableScanSelection: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let source: TimetableScanReader.Source
    @Binding var selection: Set<Int>
    @Binding var crop: TimetableScanCrop
    let onReference: (Int) -> Void
    @State private var edge = Edge.top
    private enum Edge: String, CaseIterable, Hashable {
        case top = "上方", bottom = "下方", left = "左侧", right = "右侧"
    }

    var body: some View {
        switch source {
        case .document(_, let images):
            Section {
                ForEach(images.indices, id: \.self) { index in
                    HStack {
                        Button {
                            onReference(index)
                        } label: {
                            Image(decorative: images[index], scale: 1)
                                .resizable().scaledToFit().frame(width: 80, height: 88)
                                .privacySensitive()
                                .overlay(alignment: .bottomTrailing) {
                                    Image(systemName: "plus.magnifyingglass")
                                        .padding(4).background(.regularMaterial, in: .circle)
                                }
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("放大第 \(index + 1) 页")
                        Toggle("第 \(index + 1) 页", isOn: Binding(
                            get: { selection.contains(index) },
                            set: { checked in
                                if checked { selection.insert(index) } else { selection.remove(index) }
                            }
                        ))
                        .tint(DesignSystem.switchTint)
                        .accessibilityIdentifier("import.scan.page.\(index + 1)")
                    }
                }
                if images.count > 1 {
                    Button(selection.count == images.count ? "取消全选" : "全选") {
                        selection = selection.count == images.count ? [] : Set(images.indices)
                    }
                }
            } header: {
                Text("选择课表页 · 已选 \(selection.count) 页")
            } footer: {
                Text("点缩略图可放大。仅识别勾选的页面，按原页码排序。请取消勾选个人资料、校历等无关页面。")
            }
        case .image(let image):
            Section {
                Image(decorative: image, scale: 1)
                    .resizable().scaledToFit()
                    .overlay { cropOverlay }
                    .frame(maxWidth: .infinity, maxHeight: 320)
                    .privacySensitive()
                if typeSize.isAccessibilitySize {
                    edgePicker.pickerStyle(.menu)
                } else {
                    edgePicker.pickerStyle(.segmented)
                }
                switch edge {
                case .top: slider($crop.top, opposite: crop.bottom)
                case .bottom: slider($crop.bottom, opposite: crop.top)
                case .left: slider($crop.left, opposite: crop.right)
                case .right: slider($crop.right, opposite: crop.left)
                }
                Button("放大查看识别区域", systemImage: "plus.magnifyingglass") { onReference(0) }
                if crop != TimetableScanCrop() {
                    Button("恢复整张图片", systemImage: "arrow.uturn.backward") { crop = TimetableScanCrop() }
                }
            } header: {
                Text("选择识别区域")
            } footer: {
                Text("可从四边裁去姓名、学号和无关内容。只识别框内区域，请保留星期和节次。原图不会改变。")
            }
        }
    }

    private var edgePicker: some View {
        Picker("裁剪边缘", selection: $edge) {
            ForEach(Edge.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
    }

    private func slider(_ value: Binding<Double>, opposite: Double) -> some View {
        HStack {
            Slider(value: value, in: 0...max(1, 90 - opposite), step: 1)
                .disabled(opposite >= 90)
                .accessibilityLabel("裁去\(edge.rawValue)")
                .accessibilityValue("\(Int(value.wrappedValue))%")
                .accessibilityIdentifier("import.scan.crop")
            Text("\(Int(value.wrappedValue))%").monospacedDigit().accessibilityHidden(true)
        }
    }

    private var cropOverlay: some View {
        GeometryReader { proxy in
            if let rect = crop.rect(in: proxy.size), crop != TimetableScanCrop() {
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: proxy.size))
                    path.addRect(rect)
                }
                .fill(.black.opacity(0.75), style: FillStyle(eoFill: true))
                Path(rect).stroke(.black, lineWidth: 3)
                Path(rect).stroke(.white, lineWidth: 1.5)
            }
        }
    }
}

/// 校对时仅展示实际送去识别的部分，避免重新显示已裁掉的个人信息。
struct TimetableScanReference: View {
    @Environment(\.dismiss) private var dismiss
    let source: TimetableScanReader.Source
    let index: Int
    let crop: TimetableScanCrop
    @State private var image: CGImage?
    @State private var failed = false
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        NavigationStack {
            Group {
                if let image {
                    GeometryReader { proxy in
                        let width = CGFloat(image.width)
                        let height = CGFloat(image.height)
                        let fit = min(proxy.size.width / width, proxy.size.height / height)
                        let scale = fit * min(max(zoom * pinch, 1), 6)
                        ScrollView([.horizontal, .vertical]) {
                            Image(decorative: image, scale: 1)
                                .resizable().frame(width: width * scale, height: height * scale)
                                .frame(minWidth: proxy.size.width, minHeight: proxy.size.height)
                                .privacySensitive()
                        }
                        .simultaneousGesture(MagnifyGesture().updating($pinch) { value, state, _ in
                            state = value.magnification
                        }.onEnded { value in
                            zoom = min(max(zoom * value.magnification, 1), 6)
                        })
                    }
                    .safeAreaInset(edge: .bottom) {
                        Slider(value: $zoom, in: 1...6) {
                            Text("放大倍数")
                        } minimumValueLabel: {
                            Image(systemName: "minus.magnifyingglass")
                        } maximumValueLabel: {
                            Image(systemName: "plus.magnifyingglass")
                        }
                        .accessibilityValue("\(Int(zoom * 100))%")
                        .padding().background(.bar)
                    }
                } else if failed {
                    ContentUnavailableView("无法显示原件", systemImage: "doc.questionmark")
                } else {
                    ProgressView("正在读取原件…")
                }
            }
            .navigationTitle("识别区域 · 第 \(index + 1) 页")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .task {
                do { image = try await TimetableScanReader().reference(source, index: index, crop: crop) }
                catch { failed = !Task.isCancelled }
            }
        }
    }
}
