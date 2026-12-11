import SwiftUI

/// 记录页: 历史领取记录, 支持按账号筛选
struct HistoryView: View {
    @EnvironmentObject var accounts: AccountStore
    @EnvironmentObject var history: HistoryStore

    @State private var filterAccountId: UUID?

    private var filtered: [ClaimRecord] {
        if let id = filterAccountId {
            return history.records(for: id)
        }
        return history.records
    }

    var body: some View {
        NavigationStack {
            Group {
                if history.records.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 44))
                            .foregroundColor(.secondary)
                        Text("暂无领取记录")
                            .font(.headline)
                        Text("每次真实领取/复查的结果都会记录在这里")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                } else {
                    recordList
                }
            }
            .navigationTitle("记录")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button("清空全部记录", role: .destructive) {
                            history.clear()
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
    }

    private var recordList: some View {
        List {
            Picker("账号筛选", selection: $filterAccountId) {
                Text("全部账号").tag(UUID?.none)
                ForEach(accounts.accounts) { account in
                    Text(account.displayName).tag(UUID?.some(account.id))
                }
            }

            ForEach(filtered) { record in
                NavigationLink {
                    RecordDetail(record: record)
                } label: {
                    RecordRow(record: record)
                }
            }
        }
    }
}

struct RecordRow: View {
    let record: ClaimRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(record.accountName)
                    .font(.headline)
                OutcomeBadge(outcome: record.outcome)
                Spacer()
                Text(record.at.formatted(.dateTime.month().day().hour().minute()))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            HStack(spacing: 6) {
                Text(record.kind.label)
                    .font(.caption)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.12))
                    .clipShape(Capsule())
                if let summary = record.rewardSummary {
                    Text(summary)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                if record.source != .manual {
                    Text(record.source == .auto ? "自动" : "后台")
                        .font(.caption2)
                        .foregroundColor(.orange)
                }
            }
            if let reason = record.failureReason {
                Text(reason)
                    .font(.caption)
                    .foregroundColor(.red)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 2)
    }
}

struct RecordDetail: View {
    let record: ClaimRecord

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                detailRow("账号", record.accountName)
                detailRow("类型", record.kind.label)
                detailRow("时间", record.at.formatted(.dateTime.year().month().day().hour().minute().second()))
                HStack {
                    Text("结果").foregroundColor(.secondary)
                    OutcomeBadge(outcome: record.outcome)
                }
                if let summary = record.rewardSummary {
                    detailRow("奖励内容", summary)
                }
                if let reason = record.failureReason {
                    detailRow("失败原因", reason)
                }
                if let status = record.httpStatus {
                    detailRow("HTTP 状态", "\(status)")
                }
                detailRow("来源", record.source == .manual ? "手动" : (record.source == .auto ? "前台自动" : "系统后台刷新"))

                if let excerpt = record.responseExcerpt, !excerpt.isEmpty {
                    Text("平台原始返回 (截取)")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    Text(excerpt)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
            .padding()
        }
        .navigationTitle("记录详情")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(title)
                .foregroundColor(.secondary)
            Spacer()
            Text(value)
                .multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }
}
