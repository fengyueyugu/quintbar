import SwiftUI

struct VersionUpdatePanel: View {
    private struct Release: Identifiable {
        let version: String
        let title: String
        let detail: String
        var id: String { version + "|" + title }

        init(id: String, title: String, detail: String) {
            self.version = id
            self.title = title
            self.detail = detail
        }
    }

    private static let releases = [
        Release(id: "0.3.4", title: "跨屏触控板手势接力与测试窗口修复", detail: "修复「测试手势」跨桌面空间唤起与前台遮挡问题，并补充画布点击提示；修复 MacBook 合盖状态下误将机身内建触控板标为就绪的问题；支持在通用控制跨机操作时通过雷雳「设备互联」自动复用主控端触控板完成手势触发与实时触点测试。"),
        Release(id: "0.3.3", title: "修复触控板手势投递与状态反馈", detail: "手势快捷键改为通过系统级 .cghidEventTap 并携带防改写标记发送，与键盘回放保持一致；修复辅助进程重连计数未清零的问题；在手势设置页直接展示实时识别状态、TipTap 操作说明与未触发诊断原因。"),
        Release(id: "0.3.2", title: "修复快捷工具 macOS 26 圆角黑边", detail: "改用稳定的多倍率圆角遮罩毛玻璃（NSVisualEffectView）并显式同步应用深浅外观，以透明留白与镂空 CoreAnimation 投影取代系统矩形窗口阴影，彻底消除 Mac mini 等 macOS 26 设备上的四角黑边。"),
        Release(id: "0.3.1", title: "快捷工具全面升级", detail: "参考 Alfred 重塑宽松半透明浮窗并消除圆角白边（macOS 26+ 原生 Liquid Glass，旧版圆角遮罩回退）；新增离线汉语拼音全拼/简拼/混拼与多音字修正；支持指令前缀提示（如 quit 首项为 quitall）与 Tab 补全；文件搜索默认覆盖用户目录 ~ 并升级为含拼音与修改时间的 v2 索引。"),
        Release(id: "0.2.77", title: "侧栏与子标签对齐精修", detail: "修复侧栏底部「通用设置」与版本号挤占截断的问题，统一多标签分组顶栏高度消除切换时的垂直跳动。"),
        Release(id: "0.2.76", title: "全页打磨、导航快捷键与能效优化", detail: "修复应用卸载双栏折叠与离页持续扫描、补齐快捷键查询标签与一键换用空闲键、重构菜单栏与 PDF 页排版、统一电源页暖色与全部提示色；新增 ⌘0–⌘7/⌥⌘←→ 导航快捷键与侧栏实时状态点；优化 BLE 低电量模式暂停、本地翻译端口并行探测与关窗内存回收。"),
        Release(id: "0.2.75", title: "图标语义收口与品牌图标精修", detail: "移除菜单与 Finder 页的改图标选项：仅 QuintBar 自身入口使用品牌 Logo，其余操作统一使用业务语义单色图标；精修 Q 标对称开口、单线边框与 @1x/@2x/@3x 渲染。"),
        Release(id: "0.2.73", title: "内容页配色与排版精修", detail: "修复深色模式下警示文字与次级按钮发暗不可读的问题，重做水平均衡英雄区、柔和微透图标块与快捷键列对齐，并消除压缩预设胶囊截断。"),
        Release(id: "0.2.71", title: "全面重构与界面精简", detail: "清理冗余资产与过期文档；修复后台服务检测死锁、跨屏传输竞态与新机安装升级问题；收口侧栏分组、统一浅深色快捷工具面板并精简各页文案。"),
        Release(id: "0.2.70", title: "应用卸载支持后台服务检测", detail: "卸载前识别关联的登录项与后台服务，并提示安全停用。"),
        Release(id: "0.2.69", title: "屏幕助手与键位直达", detail: "显示器页面整合多屏亮度、夜览、缩放与刷新率调节；新增可视化键位直达面板，支持单键或修饰键快速启动应用与常用动作。"),
        Release(id: "0.2.68", title: "截图与预览右键翻译", detail: "在截图结果菜单及图片预览界面补充直接翻译入口。"),
        Release(id: "0.2.67", title: "PDF 与图片翻译联动", detail: "打通暂存架、快捷工具与截图的多入口联动，并细化高分屏排版。"),
        Release(id: "0.2.66", title: "图片翻译", detail: "本地识别图上外文并按原版面回填译文，可切换原图对照与复制译文。"),
        Release(id: "0.2.65", title: "PDF 处理", detail: "本地压缩 PDF、合并、按页提取与旋转，保留目录书签并提示签名风险。"),
        Release(id: "0.2.63", title: "次级按钮与深色模式精修", detail: "统一中性半透明次级按钮样式，减少深色模式下的高对比干扰。"),
        Release(id: "0.2.61", title: "剪贴板、图片处理与应用卸载", detail: "新增本机加密剪贴板历史、离线图片批量压缩与格式转换，以及安全应用卸载工具。"),
        Release(id: "0.2.58", title: "设备互联升级为通用控制伴侣", detail: "键鼠与多屏排列交由 macOS 原生通用控制，QuintBar 负责近邻保活、雷雳亮屏联动与主控端一键断开/恢复。"),
        Release(id: "0.2.44", title: "Finder 右键菜单逐项层级", detail: "支持为每项操作独立设置显示在一级菜单、QuintBar 子菜单或隐藏，并支持拖拽排序。"),
        Release(id: "0.2.41", title: "跨版本系统兼容与架构分层", detail: "最低支持 macOS 13.0，根据系统自动选用原生玻璃或毛玻璃材质，缺失 Rust 时可自动跳过手势模块构建。"),
        Release(id: "0.2.37", title: "缩减关窗后的内存占用", detail: "主程序启用节省内存分配选项，减少打开设置和监控后滞留的空闲内存。"),
        Release(id: "0.2.36", title: "减少截图和鼠标移动资源占用", detail: "大图交付后在后台压缩底图，日常单向移动鼠标时减少重复晃动判断。"),
        Release(id: "0.2.35", title: "快捷输入本机加密存储", detail: "按键回放和文字预览改用本机独立加密文件，不再弹出钥匙串提示。"),
        Release(id: "0.2.34", title: "稳定监控刷新间隔", detail: "监控按固定节拍刷新，唤醒后跳过错过的采样，趋势图按真实时间轴绘制。"),
        Release(id: "0.2.33", title: "收起工作台减少后台开销", detail: "关窗后释放工作台视图，原地升级后保持原有菜单栏驻留状态。"),
        Release(id: "0.2.32", title: "降低系统监控后台占用", detail: "收起面板后降低采样频率，仅显示普通图标时暂停常规采集。"),
        Release(id: "0.2.30", title: "快捷工具、键盘管理与菜单栏监控", detail: "新增 ⇧⌘K 快捷工具、按设备键盘改键与复杂操作、菜单栏遮挡管理及系统监控面板。"),
        Release(id: "0.2.10", title: "电源与休眠管理", detail: "新增出行休眠体检、阻止休眠应用扫描、服务器常驻与内建屏黑屏。"),
        Release(id: "0.2.6", title: "截图、暂存架与桌面操作", detail: "支持框选后直接钉图或入架、暂存架侧边收起与触控板多指手势。"),
        Release(id: "0.2.1", title: "首次安装与在线更新", detail: "支持权限状态自检、源码校验更新与菜单栏备用入口。"),
        Release(id: "0.1.55", title: "界面重构与外观主题", detail: "拆分截图、录屏与 OCR 页面，加入浅色/深色/跟随系统主题切换。"),
        Release(id: "0.1.44", title: "区域录屏与剪辑", detail: "支持单屏最长 60 秒区域录制、区间裁剪与 MP4 导出。"),
        Release(id: "0.1.42", title: "屏幕取字、应用速查与暂存架", detail: "新增离线框选取字、前台应用快捷键速查浮窗与暂存架。")
    ]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var updater: OnlineUpdateController
    let version: String
    private let identity = PermissionIdentity.current()

    private var history: [Release] {
        Self.releases
    }

    private var statusIcon: String {
        switch updater.phase {
        case .upToDate: "checkmark.circle.fill"
        case .offline: "wifi.slash"
        case .failed: "exclamationmark.triangle.fill"
        case .updateAvailable, .readyToInstall: "arrow.down.circle.fill"
        default: "info.circle"
        }
    }

    private var statusColor: Color {
        switch updater.phase {
        case .upToDate: WorkbenchColors.success(for: scheme)
        case .failed, .offline: WorkbenchColors.attention(for: scheme)
        default: .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 13) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("版本与更新").font(.title2.weight(.semibold))
                    Text("本机版本 v\(version) · \(updater.installPath)")
                        .font(.caption).workbenchSecondaryText().lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Button(action: { updater.checkNow() }) {
                    HStack(spacing: 7) {
                        if updater.phase == .checking {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text(updater.phase == .checking ? "正在检查…" : "检查更新")
                    }
                }
                .workbenchActionButton(primary: true)
                .disabled(updater.checkingDisabled)
            }
            if updater.phase != .idle {
                Label(updater.sourceProgress ?? updater.phase.label, systemImage: statusIcon)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(statusColor)
                if let checked = updater.lastChecked {
                    Text("上次成功检查 " + checked.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let issue = updater.sourceIssue {
                Label(issue, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(WorkbenchColors.attention(for: scheme))
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            if updater.canCheck {
                Toggle(updater.isSourceChannel ? "启动时和运行期间每 6 小时检查更新" : "启动时检查更新",
                       isOn: $updater.automaticChecksEnabled).toggleStyle(.checkbox).font(.callout)
            }
            if updater.isSourceChannel {
                if case .updateAvailable(let target, _) = updater.phase {
                    Button("在线更新至 v" + target + " 并重新打开") { updater.updateFromSource() }
                        .workbenchActionButton(primary: true)
                }
                Text("GitHub 源码版 · 点击更新后下载并验证来源，在本机编译后重启。需 Xcode、Python 3 和 Rust。")
                    .font(.caption).workbenchSecondaryText().fixedSize(horizontal: false, vertical: true)
            }
            if !updater.canCheck || updater.isSourceChannel {
                HStack {
                    Link("手动下载最新源码", destination: URL(string: "https://github.com/fengyueyugu/quintbar/releases/latest")!)
                    Text("解压后运行 ./build.sh && ./Scripts/install.sh").textSelection(.enabled)
                }.font(.caption)
                if identity.isAdHoc {
                    Text("此副本使用临时签名，更新后如权限未生效，请打开「权限与签名」重新申请。")
                        .font(.caption).foregroundStyle(WorkbenchColors.attention(for: scheme))
                }
            }
            if case .readyToInstall = updater.phase {
                Toggle("空闲后自动安装更新", isOn: $updater.automaticallyUpdatesEnabled).toggleStyle(.checkbox)
                    .font(.callout)
                Button("立即安装并重新打开") {
                    _ = updater.installNow(forceIgnoreSessions: true)
                }
                .workbenchActionButton(primary: true)
            }
            Divider()
            Text("版本更新历史").font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(history) { release in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 9) {
                                Text("v" + release.version).font(.system(.callout, design: .monospaced).weight(.semibold))
                                Text(release.title).font(.callout.weight(.semibold))
                            }
                            Text(release.detail).font(.callout).workbenchSecondaryText()
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: updater.isSourceChannel ? 204 : 260)
            HStack {
                Spacer()
                Button("关闭") { dismiss() }.workbenchActionButton().keyboardShortcut(.cancelAction)
            }
        }
        .padding(22)
        .frame(width: 530)
        .quintbarOnChange(of: updater.isApplying, initial: true) { _, installing in
            if installing { dismiss() }
        }
    }
}
