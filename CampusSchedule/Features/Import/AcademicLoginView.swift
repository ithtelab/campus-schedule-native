import SwiftUI
import WebKit

/// 在 App 内登录教务系统并提取课表。
///
/// 流程：打开学校入口 → 用户自行登录 → 进入课表页 → 点「提取课表」。
/// WebView 默认使用临时会话。仅在用户选择自动检查时提取当前课表页所需的 Cookie。
struct AcademicLoginView: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSize

    let school: SchoolEntry
    let reconnecting: Bool
    let onImported: (Int) -> Void
    @State private var isLoading = true
    @State private var hasLoadedPage = false
    @State private var loadError: String?
    @State private var lastError: String?
    @State private var plan: ImportPlanner.Plan?
    @State private var pageChoices: PageChoices?
    @State private var pendingPage: (PageChoices, ParseOutcome)?
    @State private var importedCount = 0
    @State private var extracting = false
    @State private var numbering: AcademicSystemProfile.WeekdayNumbering = .automatic
    @State private var connecting = false
    @State private var operation: Task<Void, Never>?
    @State private var pageRevision = UUID()
    @State private var pageChanged = false
    @State private var consentSheet: AcademicConsent?
    @State private var consent: AcademicConsent?
    @State private var pendingReconnect: AcademicConsent?
    @State private var refreshCandidate: RefreshCandidate?
    @State private var importedAfterEditing = false
    @State private var configured = false
    /// 由 WebViewHost 在创建时回填，供提取按钮读取页面。
    @State private var webViewRef: WKWebView?

    private struct PageChoices: Identifiable {
        let id = UUID()
        let term: TermSummary
        let revision: UUID
        let url: URL?
        let candidates: [ParseOutcome]
    }

    private struct RefreshCandidate {
        let consent: AcademicConsent
        let cookies: [AcademicRefreshCookie]
        let baseline: Set<ParsedCourse>
        let numbering: AcademicSystemProfile.WeekdayNumbering
        let pageHTML: String
    }

    private var refresh: AcademicRefreshService { .shared }
    private var busy: Bool { extracting || connecting }
    private var term: TermSummary? { store.terms.first { $0.id == store.activeTermID } }

    private var refreshScope: AcademicRefreshScope? {
        guard !store.isPreview, hasLoadedPage, !isLoading, let entrance = URL(string: school.url),
              let page = webViewRef?.url, let scope = AcademicRefreshScope(entrance: entrance, page: page),
              AcademicVerifiedSource.permitsReuse(scope) else { return nil }
        return scope
    }

    var body: some View {
        NavigationStack {
            Group {
                if school.hasWebEntrance, let url = URL(string: school.url) {
                    webContent(url)
                } else {
                    emptyAddressView
                }
            }
            .navigationTitle(school.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { operation?.cancel(); dismiss() }
                        .disabled(connecting)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(reconnecting ? "核对课表" : "提取课表") {
                        if reconnecting || (pageChanged && refreshScope != nil) { chooseMode() }
                        else { extract(using: consent) }
                    }
                    .accessibilityIdentifier("academic.extract")
                    .disabled(isLoading || busy || !hasLoadedPage || store.storageReadOnly
                              || (reconnecting && (refreshScope == nil || refresh.busy)))
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("返回上一页", systemImage: "chevron.backward") {
                        webViewRef?.goBack()
                    }
                    .disabled(busy || webViewRef?.canGoBack != true)
                    Spacer()
                    Menu {
                        Picker("星期格式", selection: $numbering) {
                            ForEach(AcademicSystemProfile.WeekdayNumbering.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                    } label: { Label("星期格式", systemImage: "calendar") }
                    .disabled(busy)
                }
            }
            .interactiveDismissDisabled(connecting)
            .onAppear {
                if reconnecting, !configured, let connection = refresh.connection {
                    numbering = .init(rawValue: connection.numbering) ?? .automatic
                    configured = true
                }
            }
            .onDisappear { operation?.cancel() }
            .onChange(of: pageRevision) { _, _ in
                if consent != nil {
                    consent = nil
                    pageChanged = true
                }
            }
            .sheet(item: $consentSheet, onDismiss: {
                if let accepted = pendingReconnect {
                    pendingReconnect = nil
                    extract(using: accepted)
                }
            }) { request in
                AcademicConsentView(request: request) { choice in
                    if reconnecting { pendingReconnect = choice }
                    else {
                        pageChanged = false
                        consent = choice.mode == .importOnly ? nil : choice
                    }
                }
            }
            .sheet(item: $pageChoices, onDismiss: previewSelectedPage) { choices in
                AcademicPageChoiceView(candidates: choices.candidates) { selected in
                    pendingPage = (choices, selected)
                    pageChoices = nil
                }
            }
            .sheet(item: $plan, onDismiss: finishImport) { plan in
                ImportPreviewView(plan: plan, hasRefreshCandidate: refreshCandidate != nil) { confirmed in
                    let count = store.applyImport(confirmed)
                    guard count > 0 else { return false }
                    if confirmed.wasEdited || confirmed.courses != plan.courses || !confirmed.warnings.isEmpty {
                        importedAfterEditing = refreshCandidate != nil
                        refreshCandidate = nil
                        consent = nil
                    }
                    importedCount = count
                    self.plan = nil
                    return true
                } onCancel: { self.plan = nil; refreshCandidate = nil }
            }
            .alert(errorTitle, isPresented: .init(
                get: { lastError != nil },
                set: { if !$0 { lastError = nil } }
            )) {
                Button("知道了", role: .cancel) {
                    lastError = nil
                    if importedCount > 0 {
                        onImported(importedCount)
                        dismiss()
                    }
                }
            } message: {
                Text(lastError ?? "")
            }
        }
    }

    private var errorTitle: String {
        if importedAfterEditing { return "课程已手动导入" }
        if importedCount > 0 { return "课程已导入，自动检查未更新" }
        return reconnecting ? "未能核对课表" : "未能提取课表"
    }

    private func webContent(_ url: URL) -> some View {
        VStack(spacing: 0) {
            if isLoading || busy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(connecting ? "正在验证教务连接…" : (extracting ? "正在提取课表…" : "正在加载…"))
                        .font(.caption)
                }
                .padding(.vertical, 5)
            }
            ZStack {
                WebViewHost(url: url, webViewRef: $webViewRef,
                            isLoading: $isLoading, hasLoadedPage: $hasLoadedPage,
                            pageRevision: $pageRevision, loadError: $loadError)
                    .opacity(loadError == nil ? 1 : 0)
                    .allowsHitTesting(loadError == nil && !busy)
                if let loadError {
                    ContentUnavailableView {
                        Label("教务页面未能打开", systemImage: "network.slash")
                    } description: {
                        Text(loadError)
                    } actions: {
                        Button("重新加载") {
                            self.loadError = nil
                            isLoading = true
                            hasLoadedPage = false
                            webViewRef?.load(URLRequest(url: webViewRef?.url ?? url))
                        }
                    }
                }
            }
            if loadError == nil { instruction }
        }
    }

    private var instruction: some View {
        let address = webViewRef?.url ?? URL(string: school.url)
        let layout = verticalSize == .compact
            ? AnyLayout(HStackLayout(spacing: 12))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
        return layout {
            VStack(alignment: .leading, spacing: 3) {
                Text(reconnecting ? "进入原账号的本学期课表，点「核对课表」" : "登录后进入「我的课表」，点「提取课表」")
                    .font(.footnote)
                if address?.scheme?.lowercased() == "http" {
                    Label("\(address?.host ?? "当前网站") · HTTP 未加密，请注意登录风险。", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(DesignSystem.inkNote)
                } else {
                    Text("\(address?.host ?? "当前网站") · \(reconnecting ? "核对时不导入课程" : "不保存密码")")
                        .font(.caption).foregroundStyle(DesignSystem.inkNote)
                }
            }
            if hasLoadedPage && !store.isPreview {
                if refreshScope == nil {
                    Text(reconnecting ? "当前网页无法重连，请打开原学校的课表页。" : "当前网页仅可手动导入。")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if !reconnecting {
                    Button(action: chooseMode) {
                        HStack(spacing: 6) {
                            Label("更新方式", systemImage: "arrow.triangle.2.circlepath")
                                .fontWeight(.medium)
                            Spacer(minLength: 6)
                            Text(pageChanged ? "页面已切换，重新选择" : (consent?.summary ?? "仅本次导入"))
                                .foregroundStyle(DesignSystem.inkNote)
                                .multilineTextAlignment(.trailing)
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                                .accessibilityHidden(true)
                        }
                        .font(.subheadline)
                        .foregroundStyle(DesignSystem.inkTitle)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                    .accessibilityIdentifier("academic.consent.show")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(DesignSystem.paper)
    }

    private var emptyAddressView: some View {
        ContentUnavailableView {
            Label("缺少教务地址", systemImage: "link.badge.plus")
        } description: {
            Text("这所学校在目录里没有登记教务系统网址。请改用「粘贴」方式导入。")
        }
    }

    private func chooseMode() {
        guard !busy, let scope = refreshScope, let term else {
            lastError = "请打开学校的课表页并确认当前学期。"
            return
        }
        let previous = refresh.connection
        if reconnecting {
            guard let previous, previous.school == school.name, previous.scope.entrance == scope.entrance,
                  previous.termID == term.id else {
                lastError = "学校或本机学期已变化，请返回原绑定学期重新登录。"
                return
            }
        } else if let consent, current(consent) {
            consentSheet = consent
            return
        }
        let retainPrevious = reconnecting ? previous : nil
        let mode: AcademicCheckMode = reconnecting
            ? (retainPrevious?.mode == .classrooms && !scope.usesHTTP ? .classrooms : .review)
            : .importOnly
        let days = AcademicCheckPolicy.retentionDays(requested: retainPrevious?.retentionDays ?? 30, usesHTTP: scope.usesHTTP)
        consentSheet = AcademicConsent(scope: scope, pageRevision: pageRevision, term: term, previousID: previous?.id,
            previousSchool: previous?.school, reconnecting: reconnecting,
            mode: mode, days: days, notify: retainPrevious?.notificationsEnabled ?? false)
    }

    private func current(_ choice: AcademicConsent) -> Bool {
        guard !store.storageReadOnly, choice.term == term, choice.scope == refreshScope, choice.pageRevision == pageRevision,
              choice.previousID == refresh.connection?.id, choice.reconnecting == reconnecting,
              choice.mode != .importOnly, !choice.scope.usesHTTP || (choice.mode == .review && choice.days == 7)
        else { return false }
        if reconnecting {
            guard let previous = refresh.connection, previous.school == school.name,
                  previous.scope.entrance == choice.scope.entrance, previous.termID == choice.term.id else { return false }
        }
        return true
    }

    private func extract(using choice: AcademicConsent?) {
        guard !busy, let webView = webViewRef, hasLoadedPage, !webView.isLoading, let term else {
            lastError = "页面或学期尚未准备好。"
            return
        }
        if let choice, !current(choice) {
            lastError = "课表页面、学期或绑定连接已变化，请重新确认更新方式。"
            consent = nil
            return
        }
        guard !reconnecting || choice != nil else { return }
        extracting = true
        refreshCandidate = nil
        importedAfterEditing = false
        let selectedNumbering = numbering
        let source = webView.url
        let revision = pageRevision
        operation = Task { @MainActor in
            defer { extracting = false; operation = nil }
            do {
                let html = try await WebContentCollector.collect(from: webView)
                try Task.checkCancellation()
                let outcomes = try await Task.detached(priority: .userInitiated) {
                    guard !AcademicCheckPolicy.looksLikeLogin(html) else { throw ImportFailure.loginPage }
                    return AcademicSystemProfile.pageCandidates(html, totalWeeks: term.totalWeeks, numbering: selectedNumbering)
                }.value
                try Task.checkCancellation()
                guard term == self.term, !store.storageReadOnly else {
                    lastError = "学期已变化，请核对学期后重新提取。"
                    return
                }
                guard source == webView.url, revision == pageRevision, !webView.isLoading, hasLoadedPage else {
                    lastError = "教务页面已变化，请确认进入课表页后重新提取。"
                    return
                }
                if outcomes.count > 1 {
                    guard !reconnecting else {
                        lastError = "有多张不同的课表，无法核对原连接。请单独打开本学期课表后重试。"
                        return
                    }
                    // 由用户选表时不读取 Cookie，也不沿用先前勾选的自动检查。
                    consent = nil
                    pageChoices = PageChoices(term: term, revision: revision, url: source, candidates: outcomes)
                    return
                }
                guard let outcome = outcomes.first, !outcome.courses.isEmpty else {
                    lastError = outcomes.first?.warnings.first ?? ImportFailure.noCourses.localizedDescription
                    return
                }
                if let warning = AcademicSystemProfile.pageLimitWarning(for: outcome) {
                    lastError = warning
                    return
                }
                // 重连不合并本机课程。按本学期作息验证学校原表，之后由服务保留原基准并独立回读比较。
                var proposal = reconnecting
                    ? ImportPlanner.plan(outcome, existing: [], totalWeeks: term.totalWeeks, periodCount: store.periods.count)
                    : store.makeImportPlan(outcome)
                var candidate: RefreshCandidate?
                if let choice, current(choice),
                   let baseline = AcademicSystemProfile.refreshBaseline(outcome, matching: proposal) {
                    let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
                    try Task.checkCancellation()
                    guard source == webView.url, !webView.isLoading, current(choice) else {
                        lastError = "页面或连接已变化，请重新核对。"
                        return
                    }
                    let now = Date()
                    let usable = cookies.map {
                        AcademicRefreshCookie(name: $0.name, value: $0.value, domain: $0.domain, path: $0.path,
                                              expires: $0.expiresDate, secure: $0.isSecure)
                    }.filter { $0.isUsable(in: choice.scope, now: now) }
                    if !usable.isEmpty {
                        candidate = RefreshCandidate(consent: choice, cookies: usable, baseline: baseline,
                                                     numbering: selectedNumbering, pageHTML: html)
                    }
                }
                if reconnecting {
                    // Never merge a fresh table during sign-in renewal. The service
                    // replays the page and compares it with the previous baseline.
                    guard let candidate else {
                        lastError = proposal.warnings.first ?? "未能确认当前课表和登录会话。请登录后打开完整的学期课表。"
                        return
                    }
                    connecting = true
                    defer { connecting = false }
                    if await connect(candidate) {
                        onImported(0)
                        dismiss()
                    } else if !Task.isCancelled {
                        lastError = refresh.message ?? "未能重新连接，请核对账号和学期后重试。"
                    }
                    return
                }
                if choice != nil && candidate == nil {
                    proposal.warnings.append("此次仅导入课程，未能建立自动检查。请核对作息、完整课表和登录状态。")
                }
                refreshCandidate = candidate
                plan = proposal
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { lastError = error.localizedDescription }
            }
        }
    }

    private func previewSelectedPage() {
        guard let (choices, outcome) = pendingPage else { return }
        pendingPage = nil
        guard !reconnecting, choices.term == term, !store.storageReadOnly, choices.revision == pageRevision,
              choices.url == webViewRef?.url, hasLoadedPage, webViewRef?.isLoading == false else {
            lastError = "教务页面或学期已变化，请重新提取。"
            return
        }
        refreshCandidate = nil
        if let warning = AcademicSystemProfile.pageLimitWarning(for: outcome) {
            lastError = warning
            return
        }
        plan = store.makeImportPlan(outcome)
    }

    private func finishImport() {
        guard !reconnecting else { return }
        let candidate = refreshCandidate
        refreshCandidate = nil
        guard importedCount > 0 else { return }
        if importedAfterEditing {
            lastError = "你在预览中修改或筛选了课程。本次仅手动导入，原有教务连接保持不变。"
            return
        }
        guard let candidate else {
            onImported(importedCount)
            dismiss()
            return
        }
        guard current(candidate.consent) else {
            lastError = "预览期间教务页面、学期或连接已变化。请核对后再开启自动检查。"
            return
        }
        connecting = true
        operation = Task { @MainActor in
            defer { connecting = false; operation = nil }
            let connected = await connect(candidate)
            guard !Task.isCancelled else { return }
            guard connected else {
                lastError = refresh.message ?? "登录会话验证未通过。已导入的课表可以继续使用。"
                return
            }
            onImported(importedCount)
            dismiss()
        }
    }

    private func connect(_ candidate: RefreshCandidate) async -> Bool {
        let choice = candidate.consent
        guard current(choice), !Task.isCancelled else { return false }
        let connected = await refresh.connect(school: school.name, term: choice.term, scope: choice.scope,
            numbering: candidate.numbering, cookies: candidate.cookies, baseline: candidate.baseline,
            mode: choice.mode, retentionDays: choice.days, notificationsEnabled: choice.notify,
            pageHTML: candidate.pageHTML, reconnecting: reconnecting, store: store)
        guard connected, !Task.isCancelled else { return false }
        if choice.notify && !store.isPreview {
            // Declining the system prompt never rolls back a successful import.
            _ = try? await CourseNotifications.shared.authorize()
        }
        return !Task.isCancelled
    }

    enum ImportFailure: LocalizedError {
        case loginPage, noCourses

        var errorDescription: String? {
            switch self {
            case .loginPage: "请先登录教务系统，再进入本学期的完整课表页。"
            case .noCourses: "找到表格但没识别出课程。可以尝试在电脑上打开课表后复制内容，用「粘贴」导入。"
            }
        }
    }
}

/// 文件和网页都在这里选一张课表。只有在后续导入预览中确认才会写入。
struct AcademicPageChoiceView: View {
    let candidates: [ParseOutcome]
    let onSelect: (ParseOutcome) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(PreviewStore.self) private var store

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("找到了 \(candidates.count) 张不同的课表。请对照课程、教室和周次，选择本学期的课表。本次仅手动导入。")
                        .font(.subheadline)
                }
                ForEach(candidates.indices, id: \.self) { index in
                    let outcome = candidates[index]
                    let courses = outcome.courses
                    Section {
                        if let warning = AcademicSystemProfile.pageLimitWarning(for: outcome) {
                            Label(warning, systemImage: "info.circle").font(.subheadline)
                        } else {
                            ForEach(Array(courses.prefix(2)), id: \.self) { course in
                                summary(course)
                            }
                            if courses.count > 2 {
                                DisclosureGroup("查看其余 \(courses.count - 2) 条安排") {
                                    ForEach(Array(courses.dropFirst(2)), id: \.self) { course in
                                        summary(course)
                                    }
                                }
                            }
                            Button("预览第 \(index + 1) 张课表") { onSelect(outcome) }
                                .accessibilityIdentifier("import.table.select.\(index)")
                        }
                    } header: {
                        Text("课表 \(index + 1) · \(courses.count) 条安排")
                    }
                }
            }
            .navigationTitle("选择课表")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            }
        }
    }

    private func summary(_ course: ParsedCourse) -> some View {
        let day = CourseSearch.weekdayName(course.weekday)
        let slot = course.startPeriod == course.endPeriod
            ? "第 \(course.startPeriod) 节" : "第 \(course.startPeriod)–\(course.endPeriod) 节"
        let weeks = CourseSearch.weeksText(course.weeks, totalWeeks: store.totalWeeks)
        let detail = CourseDisplay.details([CourseDisplay.teacher(course.teacher), CourseDisplay.room(course.room)])
        return VStack(alignment: .leading, spacing: 4) {
            Text(course.title).font(.body.weight(.medium))
            Text("\(day) \(slot) · \(weeks)").font(.subheadline)
            if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

/// 把 WKWebView 的引用透出给 SwiftUI，用于主动读取页面。
private struct WebViewHost: UIViewRepresentable {
    let url: URL
    @Binding var webViewRef: WKWebView?
    @Binding var isLoading: Bool
    @Binding var hasLoadedPage: Bool
    @Binding var pageRevision: UUID
    @Binding var loadError: String?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // 不使用全局 WebKit Cookie；后台检查只使用用户授权导入时提取的会话。
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent = WebContentCollector.desktopUserAgent
        webView.load(URLRequest(url: url))
        DispatchQueue.main.async { webViewRef = webView }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        private let parent: WebViewHost
        init(_ parent: WebViewHost) { self.parent = parent }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            parent.pageRevision = UUID()
            parent.isLoading = true
            parent.hasLoadedPage = false
            parent.loadError = nil
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.isLoading = false
            parent.hasLoadedPage = true
            parent.loadError = nil
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            fail(error)
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            fail(error)
        }

        private func fail(_ error: any Error) {
            let failure = error as NSError
            // 登录跳转取消旧导航是正常行为，不把新页面盖成错误页。
            if failure.domain == NSURLErrorDomain && failure.code == NSURLErrorCancelled { return }
            parent.isLoading = false
            parent.hasLoadedPage = false
            switch failure.domain == NSURLErrorDomain ? failure.code : 0 {
            case NSURLErrorNotConnectedToInternet:
                parent.loadError = "没有网络连接，请联网后重试。"
            case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorTimedOut:
                parent.loadError = "暂时无法连接学校教务系统，可能需要校园网或学校官方 VPN。"
            case NSURLErrorAppTransportSecurityRequiresSecureConnection:
                parent.loadError = "学校页面的连接被系统安全策略拦截，请更新 App 后重试。"
            case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted,
                 NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateHasUnknownRoot,
                 NSURLErrorServerCertificateNotYetValid:
                parent.loadError = "学校网站的安全连接验证失败，请联系学校确认入口或稍后重试。"
            default:
                parent.loadError = "教务页面加载失败，请重新加载后重试。"
            }
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            // target=_blank 的教务入口在当前会话打开，保留内存 Cookie。
            if navigationAction.targetFrame == nil,
               let scheme = navigationAction.request.url?.scheme?.lowercased(),
               scheme == "http" || scheme == "https" {
                webView.load(navigationAction.request)
            }
            return nil
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            parent.isLoading = false
            parent.hasLoadedPage = false
            parent.loadError = "页面进程已结束，请重新加载。"
        }
    }
}
