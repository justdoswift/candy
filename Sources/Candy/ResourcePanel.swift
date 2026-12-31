import SwiftUI
import CandyKit

/// Floating resource usage ledger: totals on an ink strip, then one row per
/// consumer with right-aligned memory and CPU columns (Gexi's layout).
struct ResourcePanel: View {
    @ObservedObject var store: AppStore

    private var snap: ResourceSnapshot { store.resourceSnapshot }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if snap.rows.isEmpty {
                Text("正在采样…")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 14)
            } else {
                totalStrip
                ledger
            }
        }
        .frame(width: 320)
        .modifier(GlassSurface(radius: 12))
    }

    private var header: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 7).fill(Theme.ink)
                Image(systemName: "gauge.with.dots.needle.33percent")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.panel)
            }
            .frame(width: 24, height: 24)
            Text("资源占用")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Theme.ink)
            Spacer()
            Circle().fill(Theme.success).frame(width: 6, height: 6)
            Text("实时")
                .font(.system(size: 11))
                .foregroundStyle(Theme.muted)
        }
        .padding(.leading, 15)
        .padding(.trailing, 15)
        .padding(.top, 13)
        .padding(.bottom, 10)
    }

    private var totalStrip: some View {
        let mem = splitQuantity(ResourceSampler.formatBytes(snap.totalMemoryBytes))
        let cpu = splitQuantity(ResourceSampler.formatCPU(snap.totalCPUPercent))
        return HStack(spacing: 10) {
            Text("合计")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.panel.opacity(0.68))
            Spacer()
            metric(mem.value, mem.unit)
            metric(cpu.value, cpu.unit)
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.ink))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private func metric(_ value: String, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value)
                .font(.system(size: 17, weight: .semibold, design: .monospaced))
                .foregroundStyle(Theme.panel)
            if !unit.isEmpty {
                Text(unit)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.panel.opacity(0.66))
            }
        }
        .fixedSize()
    }

    private var ledger: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("名称").frame(maxWidth: .infinity, alignment: .leading)
                Text("内存").frame(width: 78, alignment: .trailing)
                Text("CPU").frame(width: 54, alignment: .trailing)
            }
            .font(.system(size: 10.5))
            .foregroundStyle(Theme.muted)
            .padding(.horizontal, 15)
            .padding(.bottom, 4)
            ForEach(snap.rows) { row in
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Text(row.role)
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Theme.muted)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1.5)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Theme.ink.opacity(0.07)))
                        Text(row.name)
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if row.role == "CLI" {
                            if !row.label.isEmpty {
                                Text(row.label)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(Theme.muted)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Text("\(row.pid)")
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(Theme.muted)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(ResourceSampler.formatBytes(row.memoryBytes))
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Theme.ink2)
                        .frame(width: 78, alignment: .trailing)
                    Text(ResourceSampler.formatCPU(row.cpuPercent))
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Theme.ink2)
                        .frame(width: 54, alignment: .trailing)
                }
                .frame(height: 28)
                .padding(.horizontal, 15)
            }
        }
        .padding(.bottom, 10)
    }

    private func splitQuantity(_ s: String) -> (value: String, unit: String) {
        if let i = s.lastIndex(of: " ") {
            return (String(s[..<i]), String(s[s.index(after: i)...]))
        }
        return (s, "")
    }
}
