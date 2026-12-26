import AppKit
import SwiftUI

struct AppUninstallerView: View {
    @ObservedObject var controller: AppUninstallerController
    @State private var showingRecycleConfirm = false

    private let tint = FeatureTint.file

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            heroSection
            SettingsNotice(
                text: "安全与可恢复原则：仅将所选应用与您手动勾选的关联数据移入系统废纸篓（支持 Finder「放回原处」），绝不物理抹除、不静默提权管理员、不触碰用户文档或共享厂商根目录。",
                tone: tint,
                symbol: "shield.lefthalf.filled"
            )
            if let error = controller.errorMessage, !error.isEmpty {
                SettingsNotice(text: error, tone: .orange, symbol: "exclamationmark.triangle.fill")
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
                let extra = resCount > 0 ? "\n同时移入已手动勾选的 \(resCount) 项关联数据（约 \(resBytes)）。" : "\n未勾选任何关联数据，仅移入应用本体。"
                Text("将把「\(app.name)」（\(app.url.path)）移入系统废纸篓。\(extra)\n\n移入后仍可在废纸篓中「放回原处」；清空废纸篓后磁盘空间才会实际释放（受 APFS 快照影响）。")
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

    private var heroSection: some View {
        SettingsHero(
            symbol: "trash.square",
            tint: tint,
            title: "应用卸载与残留管理",
            caption: "扫描本机应用的磁盘分配大小与 Spotlight 最近使用时间，核对精确 Bundle ID 关联数据后安全移入废纸篓。"
        ) {
            if controller.isScanningApps {
                Button("取消扫描") {
                    controller.cancelScan()
                }
            } else {
                Button(controller.apps.isEmpty ? "开始扫描" : "重新扫描") {
                    controller.startScan()
                }
                .buttonStyle(.borderedProminent)
                .tint(tint)
            }

            Button("打开废纸篓…") {
                controller.openSystemTrash()
            }
        } footer: {
            HStack(spacing: 8) {
                if controller.isScanningApps {
                    ProgressView().controlSize(.small)
                    Text("正在统计应用体积（\(controller.sizedAppCount) / \(max(1, controller.apps.count))）…")
                        .font(.callout.monospacedDigit())
                } else {
                    Text("共 \(controller.apps.count) 款应用 · 当前列表显示 \(controller.filteredApps.count) 款")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let msg = controller.statusMessage, !msg.isEmpty {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private var filterBarCard: some View {
        SettingsCard {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("按应用名称、Bundle ID 或安装路径筛选…", text: $controller.query)
                    .textFieldStyle(.roundedBorder)

                Picker("排序方式", selection: $controller.sortOrder) {
                    ForEach(AppSortOrder.allCases) { order in
                        Text(order.title).tag(order)
                    }
                }
                .labelsHidden()
                .frame(width: 195)

                Toggle("隐藏受保护应用", isOn: $controller.hideProtectedApps)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    @ViewBuilder
    private var mainSplitArea: some View {
        let list = controller.filteredApps
        if list.isEmpty {
            SettingsCard {
                QuintBarEmptyStateView(
                    controller.isScanningApps ? "正在扫描本机应用程序…" : "没有匹配的可显示应用",
                    systemImage: "app.dashed",
                    description: controller.hideProtectedApps
                        ? "已自动隐藏系统内置与受保护应用；可清空搜索词或关闭「隐藏受保护应用」查看全部。"
                        : "点击顶部「重新扫描」刷新应用目录。"
                )
                .frame(minHeight: 240)
            }
        } else {
            HStack(alignment: .top, spacing: 14) {
                appListCard(list)
                    .frame(minWidth: 340, maxWidth: 390)
                detailAndResidualsCard
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func appListCard(_ list: [InstalledAppRecord]) -> some View {
        SettingsCard(
            title: "应用程序列表",
            caption: "体积为磁盘分配大小；最近使用时间来自系统 Spotlight 元数据。"
        ) {
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(list) { app in
                        AppInventoryRow(
                            app: app,
                            isSelected: controller.selectedApp?.id == app.id,
                            onSelect: { controller.selectedAppID = app.id }
                        )
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
            .frame(minHeight: 360, maxHeight: 460)
        }
    }

    private var detailAndResidualsCard: some View {
        SettingsCard(
            title: controller.selectedApp?.name ?? "应用详情",
            caption: controller.selectedApp?.bundleID
        ) {
            if let app = controller.selectedApp {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                            .resizable()
                            .frame(width: 42, height: 42)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(app.name)
                                    .font(.system(size: 15, weight: .semibold))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Text("v\(app.version)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize()
                            }
                            Text((app.url.path as NSString).abbreviatingWithTildeInPath)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        Button("在 Finder 中显示") {
                            controller.revealInFinder(app.url)
                        }
                        .controlSize(.small)
                    }

                    HStack(spacing: 16) {
                        Label(
                            app.allocatedBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "计算体积中…",
                            systemImage: "internaldrive"
                        )
                        Label(
                            "最近使用：" + Self.formatLastUsed(app.lastUsedAt),
                            systemImage: "clock"
                        )
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    Divider()

                    if let protection = app.protection {
                        SettingsNotice(
                            text: "\(protection.badgeTitle)：\(protection.explanation)",
                            tone: .secondary,
                            symbol: "lock.fill"
                        )
                    } else {
                        residualsSection(for: app)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            } else {
                Spacer().frame(height: 160)
            }
        }
    }

    @ViewBuilder
    private func residualsSection(for app: InstalledAppRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("关联数据（默认全部不勾选）")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if !controller.residualScan.exactItems.isEmpty {
                    Button("勾选精确匹配项") {
                        controller.selectAllExactResiduals()
                    }
                    .controlSize(.mini)
                }
                if controller.selectedResidualCount > 0 {
                    Button("全部取消") {
                        controller.deselectAllResiduals()
                    }
                    .controlSize(.mini)
                }
            }

            if controller.isScanningResiduals {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在扫描 ~/Library 关联目录…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 16)
            } else if controller.residualScan.items.isEmpty {
                Text("在 ~/Library 常规目录中未发现与 \(app.bundleID) 匹配的残留数据。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(controller.residualScan.exactItems) { item in
                            ResidualCheckRow(
                                item: item,
                                onToggle: { controller.toggleResidualSelection(id: item.id) },
                                onReveal: { controller.revealInFinder(item.url) }
                            )
                        }

                        if !controller.residualScan.reviewItems.isEmpty {
                            Text("以下按应用名称匹配，可能与同厂其他软件共享，请逐一核对后再勾选：")
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .padding(.top, 6)
                            ForEach(controller.residualScan.reviewItems) { item in
                                ResidualCheckRow(
                                    item: item,
                                    onToggle: { controller.toggleResidualSelection(id: item.id) },
                                    onReveal: { controller.revealInFinder(item.url) }
                                )
                            }
                        }
                    }
                }
                .frame(minHeight: 160, maxHeight: 240)
            }

            if controller.residualScan.tccSkippedCount > 0 {
                Text("注：有 \(controller.residualScan.tccSkippedCount) 个受系统隐私保护的沙箱目录未读取（不影响应用本体卸载）。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Divider()

            HStack {
                let appBytes = app.allocatedBytes ?? 0
                let totalSelectedBytes = appBytes + controller.residualScan.selectedTotalBytes
                Text("预计移入废纸篓：\(ByteCountFormatter.string(fromByteCount: totalSelectedBytes, countStyle: .file))")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(role: .destructive) {
                    showingRecycleConfirm = true
                } label: {
                    let count = controller.selectedResidualCount
                    Text(count > 0 ? "移入废纸篓（含 \(count) 项关联数据）…" : "仅将应用移入废纸篓…")
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(controller.isUninstalling)
            }
        }
    }

    static func formatLastUsed(_ date: Date?) -> String {
        guard let date else { return "暂无记录" }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        formatter.locale = Locale(identifier: "zh_CN")
        return formatter.string(from: date)
    }
}

private struct AppInventoryRow: View {
    let app: InstalledAppRecord
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                .resizable()
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(app.name)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? .white : .primary)
                        .lineLimit(1)
                    if let protection = app.protection {
                        Text(protection.badgeTitle)
                            .font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                isSelected ? Color.white.opacity(0.22) : Color.secondary.opacity(0.15),
                                in: Capsule()
                            )
                            .foregroundStyle(isSelected ? .white : .secondary)
                    }
                }
                HStack(spacing: 6) {
                    Text("使用：" + AppUninstallerView.formatLastUsed(app.lastUsedAt))
                    Text("·")
                    Text(app.allocatedBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "统计中…")
                }
                .font(.system(size: 11))
                .foregroundStyle(isSelected ? .white.opacity(0.84) : .secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 4)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? FeatureTint.file : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
    }
}

private struct ResidualCheckRow: View {
    let item: AppResidualItem
    let onToggle: () -> Void
    let onReveal: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onToggle) {
                Image(systemName: item.isSelected ? "checkmark.square.fill" : "square")
                    .foregroundStyle(item.isSelected ? Color.accentColor : .secondary)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.category.rawValue)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(item.confidence == .needsManualReview ? .orange : .primary)
                    Text(ByteCountFormatter.string(fromByteCount: item.allocatedBytes, countStyle: .file))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text(item.relativeDisplayPath)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 4)

            Button(action: onReveal) {
                Image(systemName: "magnifyingglass.circle")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("在 Finder 中查看此路径")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}
