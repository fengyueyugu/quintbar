import AppKit
import SwiftUI

struct AppUninstallerView: View {
    @ObservedObject var controller: AppUninstallerController
    @State private var showingRecycleConfirm = false
    @Environment(\.colorScheme) private var scheme

    private var accent: Color { WorkbenchColors.accent(for: scheme) }
    private var controlTint: Color { WorkbenchColors.controlTint(for: scheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            heroSection
            if let error = controller.errorMessage, !error.isEmpty {
                SettingsNotice(text: error, tone: WorkbenchColors.attention(for: scheme), symbol: "exclamationmark.triangle.fill")
            }
            if let receipt = controller.lastReceipt, !receipt.remainingAdminServices.isEmpty {
                postUninstallAdminNotice(for: receipt)
            }
            filterBarCard
            mainSplitArea
        }
        .onAppear {
            if controller.apps.isEmpty && !controller.isScanningApps {
                controller.startScan()
            }
        }
        .alert("确认移入废纸篓？", isPresented: $showingRecycleConfirm) {
            Button("取消", role: .cancel) {}
            Button("移入废纸篓", role: .destructive) {
                Task {
                    await controller.performUninstallSelected(requestQuitIfRunning: false)
                }
            }
        } message: {
            if let app = controller.selectedApp {
                let resCount = controller.selectedResidualCount
                let resBytes = ByteCountFormatter.string(fromByteCount: controller.residualScan.selectedTotalBytes, countStyle: .file)
                let extra = resCount > 0
                    ? "\n同时移入已手动勾选的 \(resCount) 项关联数据（约 \(resBytes)）。"
                    : "\n未勾选任何关联数据，仅移入应用本体。"
                let userSvcCount = controller.residualScan.userBackgroundServices.count
                let adminSvcCount = controller.residualScan.adminBackgroundServices.count
                let svcNote: String = {
                    var note = ""
                    if userSvcCount > 0 {
                        note += "\n\n卸载前将自动停用 \(userSvcCount) 项用户态后台服务（SMAppService / LaunchAgent），避免卸载后系统反复弹出「找不到该文件」。"
                    }
                    if adminSvcCount > 0 {
                        note += "\n检测到 \(adminSvcCount) 项系统级守护进程或系统扩展（需管理员权限），移入废纸篓后请在「登录项与扩展」中关闭或使用终端命令清理。"
                    }
                    return note
                }()
                Text("将把「\(app.name)」（\(app.url.path)）移入系统废纸篓。\(extra)\(svcNote)\n\n移入后仍可在废纸篓中右键「放回原处」恢复；清空废纸篓后磁盘空间才会实际释放（受 APFS 快照影响）。")
            }
        }
        .alert(
            "应用仍在运行中",
            isPresented: Binding(
                get: { controller.pendingRunningAppToQuit != nil },
                set: { if !$0 { controller.pendingRunningAppToQuit = nil } }
            )
        ) {
            Button("取消", role: .cancel) {
                controller.pendingRunningAppToQuit = nil
            }
            Button("请求正常退出并移入废纸篓", role: .destructive) {
                Task {
                    await controller.performUninstallSelected(requestQuitIfRunning: true)
                }
            }
        } message: {
            let name = controller.pendingRunningAppToQuit?.name ?? "目标应用"
            Text("「\(name)」当前正在运行。QuintBar 不会强制杀死进程以免丢失未保存文档；点击继续将请求该应用正常退出，若退出成功再将其移入废纸篓。")
        }
    }

    // MARK: - Post-Uninstall Admin Follow-Up Notice

    private func postUninstallAdminNotice(for receipt: AppUninstallReceipt) -> some View {
        let attention = WorkbenchColors.attention(for: scheme)
        let labels = receipt.remainingAdminServices.map(\.label).joined(separator: "、")
        return SettingsCard {
            HStack(spacing: 10) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(attention)

                VStack(alignment: .leading, spacing: 2) {
                    Text("「\(receipt.appName)」包含 \(receipt.remainingAdminServices.count) 项系统级后台服务/扩展，QuintBar 不会静默提权")
                        .font(.system(size: 12, weight: .semibold))
                    Text(labels)
                        .font(.system(size: 10.5, design: .monospaced))
                        .workbenchSecondaryText()
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 6)

                if let commands = receipt.remainingAdminCleanupCommands {
                    Button("复制 sudo 命令") {
                        controller.copyAdminCleanupCommands(commands)
                    }
                    .controlSize(.small)
                    .workbenchSecondaryButton()
                }

                Button("登录项与扩展…") {
                    controller.openLoginItemsSettings()
                }
                .controlSize(.small)
                .workbenchSecondaryButton()

                Button {
                    controller.dismissReceiptAdminNotice()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .workbenchTertiaryText()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭系统服务提示")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    // MARK: - Hero

    private var heroSection: some View {
        SettingsHero(
            symbol: "trash.square",
            tint: accent,
            title: "应用卸载与残留管理",
            caption: "扫描本机应用磁盘占用与最近使用时间，核对精确 Bundle ID 关联数据后移入系统废纸篓（支持「放回原处」，绝不物理抹除或静默提权）。"
        ) {
            if controller.isScanningApps {
                Button("取消扫描") {
                    controller.cancelScan()
                }
                .workbenchSecondaryButton()
            } else {
                Button(controller.apps.isEmpty ? "开始扫描" : "重新扫描") {
                    controller.startScan()
                }
                .workbenchGlassButton(prominent: true)
                .tint(controlTint)
            }

            Button("打开废纸篓…") {
                controller.openSystemTrash()
            }
            .workbenchSecondaryButton()
        } footer: {
            heroFooter
        }
    }

    @ViewBuilder
    private var heroFooter: some View {
        let totalDiscoveredBytes = controller.filteredApps.compactMap(\.allocatedBytes).reduce(0, +)
        let totalStr = ByteCountFormatter.string(fromByteCount: totalDiscoveredBytes, countStyle: .file)

        if controller.isScanningApps {
            let total = max(1, controller.apps.count)
            let progress = min(1.0, Double(controller.sizedAppCount) / Double(total))
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在统计磁盘分配体积 \(controller.sizedAppCount) / \(total)…")
                        .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                    Spacer()
                    if totalDiscoveredBytes > 0 {
                        Text("已累计 \(totalStr)")
                            .font(.caption.monospacedDigit())
                            .workbenchSecondaryText()
                    }
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(scheme == .dark ? 0.10 : 0.07))
                        Capsule()
                            .fill(accent)
                            .frame(width: max(6, geo.size.width * progress))
                    }
                }
                .frame(height: 3.5)
            }
        } else {
            HStack(spacing: 8) {
                Circle()
                    .fill(WorkbenchColors.success(for: scheme))
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text("当前显示 \(controller.filteredApps.count) / \(controller.apps.count) 款应用")
                    .font(.system(size: 12.5, weight: .medium))
                if totalDiscoveredBytes > 0 {
                    Text("·")
                        .workbenchTertiaryText()
                    Text("合计占用 \(totalStr)")
                        .font(.system(size: 12.5).monospacedDigit())
                        .workbenchSecondaryText()
                }
                Spacer()
                if let msg = controller.statusMessage, !msg.isEmpty {
                    Text(msg)
                        .font(.caption)
                        .workbenchTertiaryText()
                        .lineLimit(1)
                }
            }
        }
    }

    // MARK: - Compact Filter & Sort Toolbar

    private var filterBarCard: some View {
        SettingsCard {
            HStack(spacing: 10) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(accent)
                    TextField("搜索应用名称、Bundle ID 或路径…", text: $controller.query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .quintbarFocusEffectDisabled()
                    if !controller.query.isEmpty {
                        Button {
                            controller.query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .workbenchTertiaryText()
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清空搜索词")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(scheme == .dark ? 0.055 : 0.04))
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(.primary.opacity(0.09), lineWidth: 0.75)
                }

                HStack(spacing: 4) {
                    sortPill(.sizeDescending, shortTitle: "占用大小")
                    sortPill(.leastRecentlyUsed, shortTitle: "最久未用")
                    sortPill(.nameAscending, shortTitle: "名称 A-Z")
                }

                Divider().frame(height: 16)

                Toggle("隐藏受保护项", isOn: $controller.hideProtectedApps)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.system(size: 12))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
        }
    }

    private func sortPill(_ order: AppSortOrder, shortTitle: String) -> some View {
        let selected = controller.sortOrder == order
        return Button {
            controller.sortOrder = order
        } label: {
            Text(shortTitle)
                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(selected ? accent : .primary.opacity(0.78))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(selected ? accent.opacity(scheme == .dark ? 0.18 : 0.11) : Color.primary.opacity(0.04))
                )
                .overlay {
                    if selected {
                        Capsule().strokeBorder(accent.opacity(0.32), lineWidth: 1)
                    }
                }
        }
        .buttonStyle(WorkbenchPress())
    }

    // MARK: - Equal-Height Single-Viewport Split Workspace

    @ViewBuilder
    private var mainSplitArea: some View {
        let list = controller.filteredApps
        if list.isEmpty {
            SettingsCard {
                QuintBarEmptyStateView(
                    controller.isScanningApps ? "正在扫描本机应用程序…" : "没有匹配的可显示应用",
                    systemImage: "app.dashed",
                    description: controller.hideProtectedApps
                        ? "已自动隐藏系统内置与受保护应用；可清空搜索词或关闭「隐藏受保护项」查看全部。"
                        : "点击顶部「重新扫描」刷新应用目录。"
                )
                .frame(height: 360)
            }
        } else {
            let maxBytes = max(Int64(1), list.compactMap(\.allocatedBytes).max() ?? 1)
            HStack(alignment: .top, spacing: 12) {
                appListCard(list, maxBytes: maxBytes)
                    .frame(minWidth: 330, maxWidth: 374)
                detailAndResidualsCard
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func appListCard(_ list: [InstalledAppRecord], maxBytes: Int64) -> some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("已安装应用")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    Text("磁盘占用")
                        .font(.system(size: 11))
                        .workbenchTertiaryText()
                }
                .padding(.horizontal, 14)
                .padding(.top, 11)
                .padding(.bottom, 6)

                Divider().opacity(0.6)

                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(list) { app in
                            AppInventoryRow(
                                app: app,
                                maxAllocatedBytes: maxBytes,
                                isSelected: controller.selectedApp?.id == app.id,
                                accent: accent,
                                onSelect: { controller.selectedAppID = app.id }
                            )
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                }
            }
            .frame(height: 350)
        }
    }

    private var detailAndResidualsCard: some View {
        SettingsCard {
            if let app = controller.selectedApp {
                VStack(alignment: .leading, spacing: 10) {
                    selectedAppHeader(for: app)

                    Divider().opacity(0.65)

                    if let protection = app.protection {
                        VStack(alignment: .leading, spacing: 10) {
                            SettingsNotice(
                                text: "\(protection.badgeTitle)：\(protection.explanation)",
                                tone: .secondary,
                                symbol: "lock.shield.fill"
                            )
                            Spacer(minLength: 0)
                        }
                    } else {
                        residualsInspector(for: app)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 10)
                .frame(height: 350)
            } else {
                Spacer().frame(height: 350)
            }
        }
    }

    private func selectedAppHeader(for app: InstalledAppRecord) -> some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.primary.opacity(scheme == .dark ? 0.06 : 0.035))
                    .frame(width: 46, height: 46)
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                    .resizable()
                    .frame(width: 38, height: 38)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(app.name)
                        .font(.system(size: 15.5, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Text("v\(app.version)")
                        .font(.system(size: 10.5, weight: .medium, design: .rounded).monospacedDigit())
                        .workbenchSecondaryText()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .fixedSize()

                    Spacer(minLength: 6)

                    Button {
                        controller.revealInFinder(app.url)
                    } label: {
                        Label("Finder", systemImage: "folder")
                    }
                    .controlSize(.small)
                    .workbenchSecondaryButton()
                    .help("在 Finder 中定位应用包")
                }

                HStack(spacing: 8) {
                    Text(app.bundleID)
                        .font(.system(size: 11, design: .monospaced))
                        .workbenchSecondaryText()
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("·")
                        .workbenchTertiaryText()
                    Text("最近使用 " + Self.formatLastUsed(app.lastUsedAt))
                        .font(.system(size: 11))
                        .workbenchTertiaryText()
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }

                Text((app.url.path as NSString).abbreviatingWithTildeInPath)
                    .font(.system(size: 10.5, design: .monospaced))
                    .workbenchTertiaryText()
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }

    @ViewBuilder
    private func residualsInspector(for app: InstalledAppRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("~/Library 关联数据")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("\(controller.residualScan.items.count)")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .workbenchSecondaryText()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                Text("默认不勾选")
                    .font(.system(size: 11))
                    .workbenchTertiaryText()

                Spacer()

                if !controller.residualScan.exactItems.isEmpty {
                    Button("全选精确项") {
                        controller.selectAllExactResiduals()
                    }
                    .controlSize(.mini)
                    .workbenchSecondaryButton()
                }
                if controller.selectedResidualCount > 0 {
                    Button("清空勾选") {
                        controller.deselectAllResiduals()
                    }
                    .controlSize(.mini)
                    .workbenchSecondaryButton()
                }
            }

            if controller.residualScan.hasAnyBackgroundServices {
                backgroundServicesBanner
            }

            // Scrollable residual list filling flexible middle space
            Group {
                if controller.isScanningResiduals {
                    VStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在检索 ~/Library 关联目录…")
                            .font(.caption)
                            .workbenchSecondaryText()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if controller.residualScan.items.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "checkmark.seal")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(WorkbenchColors.success(for: scheme))
                        Text("未发现与 \(app.bundleID) 匹配的常规残留目录")
                            .font(.system(size: 12))
                            .workbenchSecondaryText()
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(scheme == .dark ? 0.03 : 0.02))
                    )
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(controller.residualScan.exactItems) { item in
                                ResidualCheckRow(
                                    item: item,
                                    accent: accent,
                                    onToggle: { controller.toggleResidualSelection(id: item.id) },
                                    onReveal: { controller.revealInFinder(item.url) }
                                )
                            }

                            if !controller.residualScan.reviewItems.isEmpty {
                                HStack(spacing: 5) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.system(size: 10.5))
                                    Text("以下按应用名称匹配，可能与同厂软件共享，请核对后再勾选：")
                                        .font(.system(size: 11, weight: .medium))
                                }
                                .foregroundStyle(WorkbenchColors.attention(for: scheme))
                                .padding(.top, 4)
                                .padding(.horizontal, 2)

                                ForEach(controller.residualScan.reviewItems) { item in
                                    ResidualCheckRow(
                                        item: item,
                                        accent: accent,
                                        onToggle: { controller.toggleResidualSelection(id: item.id) },
                                        onReveal: { controller.revealInFinder(item.url) }
                                    )
                                }
                            }
                        }
                        .padding(.trailing, 2)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }

            Divider().opacity(0.65)

            recycleFooter(for: app)
        }
    }

    private var backgroundServicesBanner: some View {
        let userServices = controller.residualScan.userBackgroundServices
        let adminServices = controller.residualScan.adminBackgroundServices
        let hasAdmin = !adminServices.isEmpty
        let tone = hasAdmin ? WorkbenchColors.attention(for: scheme) : accent
        let serviceLabelsTooltip = controller.residualScan.backgroundServices
            .map { "\($0.kind.rawValue)：\($0.label)" }
            .joined(separator: "\n")

        return HStack(spacing: 8) {
            Image(systemName: hasAdmin ? "lock.shield.fill" : "gearshape.2.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tone)

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 6) {
                    if !userServices.isEmpty {
                        Text("检测到 \(userServices.count) 项用户态后台服务（卸载前自动停用）")
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                    }
                    if !adminServices.isEmpty {
                        Text(userServices.isEmpty
                             ? "检测到 \(adminServices.count) 项系统级守护进程/扩展（需管理员清理）"
                             : "· 另有 \(adminServices.count) 项系统级服务需管理员清理")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(WorkbenchColors.attention(for: scheme))
                            .lineLimit(1)
                    }
                }
                Text(controller.residualScan.backgroundServices.map(\.label).joined(separator: " · "))
                    .font(.system(size: 10, design: .monospaced))
                    .workbenchSecondaryText()
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 4)

            if let cmds = controller.residualScan.combinedAdminCleanupCommands {
                Button("复制命令") {
                    controller.copyAdminCleanupCommands(cmds)
                }
                .controlSize(.mini)
                .workbenchSecondaryButton()
                .help("复制停用系统级守护进程的 sudo launchctl 命令")
            }

            if hasAdmin {
                Button("登录项…") {
                    controller.openLoginItemsSettings()
                }
                .controlSize(.mini)
                .workbenchSecondaryButton()
                .help("打开「系统设置 → 通用 → 登录项与扩展」")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(tone.opacity(scheme == .dark ? 0.13 : 0.08))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(tone.opacity(0.28), lineWidth: 0.85)
        }
        .help(serviceLabelsTooltip)
    }

    private func recycleFooter(for app: InstalledAppRecord) -> some View {
        let appBytes = max(0, app.allocatedBytes ?? 0)
        let resBytes = max(0, controller.residualScan.selectedTotalBytes)
        let totalBytes = appBytes + resBytes
        let appRatio = totalBytes > 0 ? Double(appBytes) / Double(totalBytes) : 1.0
        let appStr = ByteCountFormatter.string(fromByteCount: appBytes, countStyle: .file)
        let resStr = ByteCountFormatter.string(fromByteCount: resBytes, countStyle: .file)
        let totalStr = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
        let selectedCount = controller.selectedResidualCount

        return VStack(alignment: .leading, spacing: 7) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    Capsule()
                        .fill(accent.opacity(0.85))
                        .frame(width: max(8, (geo.size.width - (resBytes > 0 ? 2 : 0)) * appRatio))
                    if resBytes > 0 {
                        Capsule()
                            .fill(WorkbenchColors.attention(for: scheme).opacity(0.88))
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(height: 4.5)

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1.5) {
                    HStack(spacing: 5) {
                        Text("预计移入废纸篓：\(totalStr)")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    }
                    HStack(spacing: 8) {
                        HStack(spacing: 4) {
                            Circle().fill(accent).frame(width: 6, height: 6)
                            Text("本体 \(appStr)")
                        }
                        if selectedCount > 0 {
                            HStack(spacing: 4) {
                                Circle().fill(WorkbenchColors.attention(for: scheme)).frame(width: 6, height: 6)
                                Text("已选关联 \(resStr)（\(selectedCount) 项）")
                            }
                        } else if controller.residualScan.tccSkippedCount > 0 {
                            Text("跳过 \(controller.residualScan.tccSkippedCount) 个隐私沙箱目录")
                        }
                    }
                    .font(.system(size: 10.5).monospacedDigit())
                    .workbenchTertiaryText()
                }

                Spacer(minLength: 8)

                Button(role: .destructive) {
                    showingRecycleConfirm = true
                } label: {
                    Label(
                        selectedCount > 0 ? "移入废纸篓（含 \(selectedCount) 项）…" : "移入废纸篓…",
                        systemImage: "trash"
                    )
                }
                .workbenchGlassButton(prominent: true)
                .tint(.red)
                .disabled(controller.isUninstalling)
            }
        }
    }

    static func formatLastUsed(_ date: Date?) -> String {
        guard let date else { return "未记录" }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        formatter.locale = Locale(identifier: "zh_CN")
        return formatter.string(from: date)
    }
}

private struct AppInventoryRow: View {
    let app: InstalledAppRecord
    let maxAllocatedBytes: Int64
    let isSelected: Bool
    let accent: Color
    let onSelect: () -> Void

    @State private var hovered = false
    @Environment(\.colorScheme) private var scheme

    private var footprintRatio: CGFloat {
        guard let bytes = app.allocatedBytes, bytes > 0, maxAllocatedBytes > 0 else { return 0 }
        let linear = min(1.0, max(0.0, Double(bytes) / Double(maxAllocatedBytes)))
        return CGFloat(sqrt(linear))
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                .resizable()
                .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(app.name)
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if let protection = app.protection {
                        Text(protection.badgeTitle)
                            .font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                            .workbenchTertiaryText()
                    }

                    Spacer(minLength: 4)

                    Text(app.allocatedBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "…")
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(isSelected ? accent : WorkbenchColors.secondaryText(for: scheme))
                }

                HStack(spacing: 8) {
                    Text(AppUninstallerView.formatLastUsed(app.lastUsedAt))
                        .font(.system(size: 10.5))
                        .workbenchTertiaryText()
                        .lineLimit(1)

                    Spacer(minLength: 6)

                    ZStack(alignment: .trailing) {
                        Capsule()
                            .fill(Color.primary.opacity(scheme == .dark ? 0.09 : 0.06))
                            .frame(width: 64, height: 3.5)
                        if footprintRatio > 0 {
                            Capsule()
                                .fill(accent.opacity(isSelected ? 0.95 : 0.62))
                                .frame(width: max(4, 64 * footprintRatio), height: 3.5)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6.5)
        .background {
            if isSelected {
                shape.fill(accent.opacity(scheme == .dark ? 0.18 : 0.11))
            } else if hovered {
                shape.fill(Color.primary.opacity(scheme == .dark ? 0.05 : 0.035))
            }
        }
        .overlay {
            if isSelected {
                shape.strokeBorder(accent.opacity(scheme == .dark ? 0.36 : 0.28), lineWidth: 1)
            }
        }
        .contentShape(shape)
        .onHover { hovered = $0 }
        .onTapGesture(perform: onSelect)
    }
}

private struct ResidualCheckRow: View {
    let item: AppResidualItem
    let accent: Color
    let onToggle: () -> Void
    let onReveal: () -> Void

    @State private var hovered = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        HStack(spacing: 9) {
            Image(systemName: item.isSelected ? "checkmark.square.fill" : "square")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(item.isSelected ? accent : WorkbenchColors.tertiaryText(for: scheme))

            Image(systemName: item.category.symbol)
                .font(.system(size: 12))
                .foregroundStyle(item.isSelected ? accent : .secondary)
                .frame(width: 15)

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 6) {
                    Text(item.category.rawValue)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.primary)

                    if item.confidence == .needsManualReview {
                        Text("需核对")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(WorkbenchColors.attention(for: scheme))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 0.5)
                            .background(WorkbenchColors.attention(for: scheme).opacity(0.14), in: Capsule())
                    }
                }

                Text(item.relativeDisplayPath)
                    .font(.system(size: 10.5, design: .monospaced))
                    .workbenchSecondaryText()
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 4)

            Text(ByteCountFormatter.string(fromByteCount: item.allocatedBytes, countStyle: .file))
                .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                .workbenchSecondaryText()

            Button(action: onReveal) {
                Image(systemName: "arrow.right.circle")
                    .font(.system(size: 12.5))
                    .workbenchTertiaryText()
            }
            .buttonStyle(.plain)
            .opacity(hovered ? 1.0 : 0.7)
            .help("在 Finder 中查看此路径")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5.5)
        .background {
            if item.isSelected {
                shape.fill(accent.opacity(scheme == .dark ? 0.13 : 0.08))
            } else if hovered {
                shape.fill(Color.primary.opacity(scheme == .dark ? 0.06 : 0.04))
            } else {
                shape.fill(Color.primary.opacity(scheme == .dark ? 0.032 : 0.022))
            }
        }
        .overlay {
            if item.isSelected {
                shape.strokeBorder(accent.opacity(0.32), lineWidth: 0.85)
            }
        }
        .contentShape(shape)
        .onHover { hovered = $0 }
        .onTapGesture(perform: onToggle)
    }
}
