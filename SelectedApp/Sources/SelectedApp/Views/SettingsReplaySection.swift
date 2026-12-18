import SwiftUI
import SelectedCore

// MARK: - 历史日K缓存

extension SettingsView {

    var replayCard: some View {
        Card("历史日K缓存", subtitle: "指标快照收盘后自动回写当日K线；仅首次或清空后需重新下载") {
            VStack(alignment: .leading, spacing: 10) {
                cacheStatus
                actionRow
                progressArea
            }
        }
    }

    private var cacheStatus: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("日K缓存").font(.callout.bold())
                Spacer()
                Button("刷新") { store.refreshReplayCache() }
                    .btnSecondary()
            }
            if store.replayCache == nil && store.replayCacheLoading {
                Text("正在读取缓存概况…")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let c = store.replayCache, !c.isEmpty {
                HStack(spacing: 12) {
                    Text("\(c.codes) 只 / \(c.bars) 根")
                    Text("\(c.firstDay) ~ \(c.lastDay)")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                if store.replayIndexDayCount > 0 {
                    Text("指数日历 \(store.replayIndexDayCount) 个交易日")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("缺指数日K，请先下载日K缓存")
                        .font(.caption).foregroundStyle(Sem.warn)
                }
            } else {
                Text("缓存为空 —— 先点下面的「下载日K缓存」")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("首次全市场约 5000 次请求 / 10–20 分钟；可随时取消。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var actionRow: some View {
        HStack(spacing: 8) {
            Button("下载日K缓存") {
                store.downloadReplayCache(beg: ChinaTime.day(replayBeg), end: ChinaTime.day(replayEnd))
            }
            .btnPrimary()
            .disabled(store.busy.contains("replayDownload"))

            if store.replayDownloadTotal > 0 {
                Button("取消") { store.cancelReplay() }
                    .btnSecondary()
            }
            Spacer()
            Button {
                confirmClearReplayCache = true
            } label: {
                Label("清空缓存", systemImage: "trash")
            }
            .btnDangerFilled()
            .disabled(store.busy.contains("replayDownload") || store.busy.contains("replayClear"))
            .confirmationDialog(
                "确认清空日K缓存？",
                isPresented: $confirmClearReplayCache, titleVisibility: .visible) {
                Button("清空", role: .destructive) { store.clearReplayCache() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将删除 \(store.replayCache?.bars ?? 0) 根个股日K + "
                     + "\(store.replayCache?.indexBars ?? 0) 根指数日K，此操作不可撤销。")
            }
        }
    }

    @ViewBuilder
    private var progressArea: some View {
        if store.replayDownloadTotal > 0 {
            let done = store.replayDownloadDone
            let total = max(1, store.replayDownloadTotal)
            VStack(alignment: .leading, spacing: 3) {
                ProgressView(value: Double(done), total: Double(total))
                Text("下载中 \(done) / \(total) 只").font(.caption.monospacedDigit())
            }
        }
    }
}
