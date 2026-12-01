import AppKit
import Foundation
import SwiftUI

// MARK: - Shared Skin Colors & Compact Bilingual Controls

enum AgyPalette {
    static let emerald      = Color(red: 0.06, green: 0.66, blue: 0.45)
    static let emeraldGlow  = Color(red: 0.20, green: 0.83, blue: 0.60)
    static let cyan         = Color(red: 0.05, green: 0.62, blue: 0.90)
    static let cyanGlow     = Color(red: 0.22, green: 0.74, blue: 0.97)
    static let coral        = Color(red: 0.92, green: 0.25, blue: 0.36)
    static let coralGlow    = Color(red: 0.98, green: 0.44, blue: 0.52)
    static let amber        = Color(red: 0.90, green: 0.54, blue: 0.05)
    static let amberGlow    = Color(red: 0.98, green: 0.75, blue: 0.14)
    static let sapphire     = Color(red: 0.15, green: 0.44, blue: 0.95)
    static let violet       = Color(red: 0.51, green: 0.27, blue: 0.94)

    static func editorialBg(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.078, green: 0.078, blue: 0.086)
            : Color(red: 0.980, green: 0.976, blue: 0.965)
    }

    static func editorialBand(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.110, green: 0.110, blue: 0.122)
            : Color(red: 0.949, green: 0.941, blue: 0.922)
    }

    static func editorialTeal(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.176, green: 0.831, blue: 0.749)
            : Color(red: 0.059, green: 0.463, blue: 0.431)
    }

    static func editorialRed(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.973, green: 0.443, blue: 0.443)
            : Color(red: 0.725, green: 0.110, blue: 0.110)
    }

    static func cockpitSurface(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.105, green: 0.120, blue: 0.155).opacity(0.92)
            : Color(nsColor: .controlBackgroundColor).opacity(0.92)
    }
}

/// Ultra-concise Skin + Light/Dark + ZH/EN + Glass Chime control strip.
struct SkinSwitcherControlBar: View {
    @ObservedObject var state: AppState
    let accent: Color

    var body: some View {
        let lang = state.language
        HStack(spacing: 4) {
            Menu {
                ForEach(AppSkin.allCases) { skin in
                    Button {
                        state.selectSkin(skin)
                    } label: {
                        if state.selectedSkin == skin {
                            Label(skin.label(lang), systemImage: "checkmark")
                        } else {
                            Text(skin.label(lang))
                        }
                    }
                }

                Divider()

                ForEach(AppAppearanceMode.allCases) { mode in
                    Button {
                        state.selectAppearance(mode)
                    } label: {
                        if state.appearanceMode == mode {
                            Label(mode.title(lang), systemImage: "checkmark")
                        } else {
                            Text(mode.title(lang))
                        }
                    }
                }

                Divider()

                Button {
                    state.toggleLanguage()
                } label: {
                    Text(lang.switchActionTitle)
                }
            } label: {
                HStack(spacing: 3.5) {
                    Image(systemName: state.selectedSkin.symbolName)
                        .font(.system(size: 9.5, weight: .semibold))
                    Text(state.selectedSkin.label(lang))
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .foregroundStyle(accent)
                .padding(.horizontal, 7.5)
                .padding(.vertical, 3)
                .background(accent.opacity(0.11), in: Capsule(style: .continuous))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(accent.opacity(0.24), lineWidth: 0.75)
                )
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(L10n.tr(lang, zh: "切换皮肤 / 深浅模式 / 语言", en: "Skin · Theme · Language"))

            // 1-click Light / Dark / Auto cycle button
            Button {
                state.cycleAppearance()
            } label: {
                Image(systemName: state.appearanceMode.symbolName)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 21, height: 21)
                    .background(Color.primary.opacity(0.055), in: Circle())
            }
            .buttonStyle(.plain)
            .help("\(L10n.tr(lang, zh: "外观：", en: "Theme: "))\(state.appearanceMode.title(lang))")

            // 1-click System Glass Chime toggle
            Button {
                state.toggleChimeEnabled()
            } label: {
                Image(systemName: state.chimeEnabled ? "bell.fill" : "bell.slash")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(state.chimeEnabled ? accent : .secondary)
                    .frame(width: 21, height: 21)
                    .background(Color.primary.opacity(0.055), in: Circle())
            }
            .buttonStyle(.plain)
            .help(state.chimeEnabled
                  ? L10n.tr(lang, zh: "满血提示音：开（点击静音）", en: "Reset Chime: On (Click to mute)")
                  : L10n.tr(lang, zh: "满血提示音：静音（点击开启）", en: "Reset Chime: Muted (Click to enable)"))
        }
    }
}

struct SpecLineRow: View {
    let symbol: String
    let tint: Color
    let text: String
    var textColor: Color = .secondary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 12, alignment: .center)
            Text(text)
                .font(.system(size: 10.5))
                .foregroundStyle(textColor)
                .lineSpacing(1.5)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct ScopeBadgePill: View {
    let label: String
    let allowed: Bool
    var okColor: Color = AgyPalette.emerald
    var noColor: Color = AgyPalette.coral

    var body: some View {
        let tint = allowed ? okColor : noColor
        HStack(spacing: 3) {
            Image(systemName: allowed ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.system(size: 8.5, weight: .bold))
            Text(label)
                .font(.system(size: 9.5, weight: .semibold))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(tint.opacity(0.11), in: Capsule(style: .continuous))
        .foregroundStyle(tint)
        .fixedSize()
    }
}

// MARK: - Native Vector Gauges

struct ConcentricActivityRingDial: View {
    let outerFraction: Double
    let innerFraction: Double
    let outerColors: [Color]
    let innerColors: [Color]
    let centerText: String
    let centerSubtext: String

    var body: some View {
        let clampedOuter = min(1.0, max(0.02, outerFraction))
        let clampedInner = min(1.0, max(0.02, innerFraction))

        ZStack {
            Circle()
                .stroke(outerColors[0].opacity(0.18), lineWidth: 10)
                .frame(width: 96, height: 96)

            Circle()
                .trim(from: 0, to: clampedOuter)
                .stroke(
                    AngularGradient(
                        gradient: Gradient(colors: outerColors),
                        center: .center,
                        startAngle: .degrees(0),
                        endAngle: .degrees(360 * clampedOuter)
                    ),
                    style: StrokeStyle(lineWidth: 10, lineCap: .round)
                )
                .frame(width: 96, height: 96)
                .rotationEffect(.degrees(-90))
                .shadow(color: outerColors.last?.opacity(0.26) ?? .clear, radius: 2.5, x: 0, y: 1)
                .animation(.spring(response: 0.42, dampingFraction: 1.0), value: clampedOuter)

            Circle()
                .stroke(innerColors[0].opacity(0.18), lineWidth: 8.5)
                .frame(width: 71, height: 71)

            Circle()
                .trim(from: 0, to: clampedInner)
                .stroke(
                    AngularGradient(
                        gradient: Gradient(colors: innerColors),
                        center: .center,
                        startAngle: .degrees(0),
                        endAngle: .degrees(360 * clampedInner)
                    ),
                    style: StrokeStyle(lineWidth: 8.5, lineCap: .round)
                )
                .frame(width: 71, height: 71)
                .rotationEffect(.degrees(-90))
                .shadow(color: innerColors.last?.opacity(0.22) ?? .clear, radius: 2, x: 0, y: 1)
                .animation(.spring(response: 0.45, dampingFraction: 1.0), value: clampedInner)

            VStack(spacing: 0) {
                Text(centerText)
                    .font(.system(size: 19.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .tracking(-0.4)
                Text(centerSubtext)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 108, height: 108)
    }
}

struct SwissWatchPrecisionDial: View {
    let fraction: Double
    let valueText: String
    let countdown: String
    let label: String
    let accent: Color

    var body: some View {
        let clamped = min(1.0, max(0.0, fraction))
        VStack(spacing: 3) {
            ZStack {
                Canvas { context, size in
                    let center = CGPoint(x: size.width / 2, y: size.height / 2)
                    let radius = min(size.width, size.height) / 2 - 4
                    let startDeg = 150.0
                    let sweepDeg = 240.0

                    let tickCount = 25
                    for i in 0..<tickCount {
                        let ratio = Double(i) / Double(tickCount - 1)
                        let deg = startDeg + sweepDeg * ratio
                        let rad = deg * .pi / 180.0
                        let isMajor = (i % 6 == 0)
                        let rOuter = radius + 2.2
                        let rInner = radius - (isMajor ? 5.2 : 3.2)
                        var tick = Path()
                        tick.move(to: CGPoint(x: center.x + CGFloat(cos(rad)) * rInner, y: center.y + CGFloat(sin(rad)) * rInner))
                        tick.addLine(to: CGPoint(x: center.x + CGFloat(cos(rad)) * rOuter, y: center.y + CGFloat(sin(rad)) * rOuter))
                        context.stroke(tick, with: .color(.primary.opacity(isMajor ? 0.24 : 0.11)), lineWidth: isMajor ? 1.0 : 0.7)
                    }

                    var track = Path()
                    track.addArc(center: center, radius: radius - 7.5, startAngle: .degrees(startDeg), endAngle: .degrees(startDeg + sweepDeg), clockwise: false)
                    context.stroke(track, with: .color(.primary.opacity(0.10)), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))

                    if clamped > 0.005 {
                        let endDeg = startDeg + sweepDeg * clamped
                        var active = Path()
                        active.addArc(center: center, radius: radius - 7.5, startAngle: .degrees(startDeg), endAngle: .degrees(endDeg), clockwise: false)
                        context.stroke(active, with: .color(accent), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))

                        let endRad = endDeg * .pi / 180.0
                        let dotCenter = CGPoint(x: center.x + CGFloat(cos(endRad)) * (radius - 7.5), y: center.y + CGFloat(sin(endRad)) * (radius - 7.5))
                        let dotRect = CGRect(x: dotCenter.x - 2.3, y: dotCenter.y - 2.3, width: 4.6, height: 4.6)
                        context.fill(Path(ellipseIn: dotRect), with: .color(accent))
                    }
                }
                .frame(width: 72, height: 72)

                VStack(spacing: 1) {
                    Text(valueText)
                        .font(.system(size: 14.5, weight: .semibold))
                        .monospacedDigit()
                        .tracking(-0.3)
                    Text(countdown)
                        .font(.system(size: 9))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .offset(y: 5)
                }
                .offset(y: 2)
            }

            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }
}

struct OrbitalMiniRingGauge: View {
    let fraction: Double
    let valueText: String
    let title: String
    let subtitle: String
    let colors: [Color]
    var subtitleColor: Color = .secondary

    var body: some View {
        let clamped = min(1.0, max(0.03, fraction))
        VStack(spacing: 5) {
            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.08), lineWidth: 4.8)
                    .frame(width: 54, height: 54)

                Circle()
                    .trim(from: 0, to: clamped)
                    .stroke(
                        AngularGradient(
                            gradient: Gradient(colors: colors),
                            center: .center,
                            startAngle: .degrees(0),
                            endAngle: .degrees(360 * clamped)
                        ),
                        style: StrokeStyle(lineWidth: 4.8, lineCap: .round)
                    )
                    .frame(width: 54, height: 54)
                    .rotationEffect(.degrees(-90))
                    .animation(.spring(response: 0.38, dampingFraction: 1.0), value: clamped)

                Text(valueText)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.75)
                    .lineLimit(1)
                    .frame(width: 42)
            }

            VStack(spacing: 1) {
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 9.5))
                    .monospacedDigit()
                    .foregroundStyle(subtitleColor)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

struct ProportionalCreditBar: View {
    let infraOnlyAmount: Double
    let allInOneAmount: Double

    var body: some View {
        let total = max(0.01, infraOnlyAmount + allInOneAmount)
        let infraFrac = min(1.0, max(0.0, infraOnlyAmount / total))
        let apiFrac = min(1.0, max(0.0, allInOneAmount / total))

        GeometryReader { geo in
            let w = geo.size.width
            let hasBoth = infraFrac > 0.01 && apiFrac > 0.01
            let gap: CGFloat = hasBoth ? 3 : 0
            let avail = max(0, w - gap)
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(0.08))

                HStack(spacing: gap) {
                    if infraFrac > 0.01 {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(LinearGradient(colors: [AgyPalette.sapphire, Color(red: 0.25, green: 0.56, blue: 0.98)], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(8, avail * infraFrac))
                    }
                    if apiFrac > 0.01 {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(LinearGradient(colors: [AgyPalette.emerald, AgyPalette.emeraldGlow], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(8, avail * apiFrac))
                    }
                }
                .clipShape(Capsule(style: .continuous))
                .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
            }
        }
        .frame(height: 8.5)
    }
}

// MARK: - Skin A: Apple Activity Rings

struct RingsSkinBodyView: View {
    @ObservedObject var state: AppState
    @ObservedObject var webSync: AccountWebSyncController
    @Environment(\.colorScheme) var colorScheme

    private var lang: AppLanguage { state.language }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ringsHeroPlate
            colabPillRow
            accountAndResourcesSection
        }
    }

    private var ringsHeroPlate: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "gauge.with.dots.needle.67percent")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(L10n.tr(lang, zh: "实时配额", en: "Live Quota"))
                        .font(.system(size: 12, weight: .semibold))
                }
                Spacer()
                SkinSwitcherControlBar(state: state, accent: AgyPalette.emerald)
            }

            if let agy = state.agyQuota, !agy.buckets.isEmpty {
                HStack(spacing: 10) {
                    ringEngineColumn(
                        title: "Gemini",
                        subtitle: "Neon · Carbon · H2",
                        outer: agy.geminiFiveHour,
                        inner: agy.geminiWeekly,
                        outerColors: [AgyPalette.emerald, AgyPalette.emeraldGlow],
                        innerColors: [AgyPalette.cyan, AgyPalette.cyanGlow]
                    )

                    Rectangle()
                        .fill(Color.primary.opacity(0.06))
                        .frame(width: 0.75)
                        .padding(.vertical, 8)

                    ringEngineColumn(
                        title: "Claude · GPT",
                        subtitle: "Opus · Sonnet",
                        outer: agy.thirdPartyFiveHour,
                        inner: agy.thirdPartyWeekly,
                        outerColors: [AgyPalette.coral, AgyPalette.coralGlow],
                        innerColors: [AgyPalette.amber, AgyPalette.amberGlow]
                    )
                }
            } else {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(state.agyQuota?.errorMessage ?? L10n.tr(lang, zh: "读取配额中...", en: "Loading quotas..."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            }

            Rectangle()
                .fill(Color.primary.opacity(0.06))
                .frame(height: 0.75)

            GlobalResetRadarBar(state: state, skin: .rings)
        }
        .padding(12)
        .background(plateBackground(radius: 14))
        .overlay(plateBorder(radius: 14))
    }

    private func ringEngineColumn(
        title: String,
        subtitle: String,
        outer: QuotaBucket?,
        inner: QuotaBucket?,
        outerColors: [Color],
        innerColors: [Color]
    ) -> some View {
        let outerFrac = outer?.remainingFraction ?? 0
        let innerFrac = inner?.remainingFraction ?? 0
        return VStack(spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(title).font(.system(size: 11.5, weight: .semibold))
                Spacer(minLength: 2)
                Text(subtitle).font(.system(size: 9)).foregroundStyle(.tertiary).lineLimit(1)
            }

            ConcentricActivityRingDial(
                outerFraction: outerFrac,
                innerFraction: innerFrac,
                outerColors: outerColors,
                innerColors: innerColors,
                centerText: String(format: "%.0f%%", outerFrac * 100),
                centerSubtext: L10n.tr(lang, zh: "5h 剩余", en: "5h left")
            )

            VStack(spacing: 3) {
                ringLegendLine(
                    dotColor: outerColors[0],
                    label: L10n.tr(lang, zh: "5小时", en: "5-Hour"),
                    pct: String(format: "%.0f%%", outerFrac * 100),
                    reset: outer.map { Parsers.formatResetCountdown($0.resetTimeISO, lang: lang) } ?? "--"
                )
                ringLegendLine(
                    dotColor: innerColors[0],
                    label: L10n.tr(lang, zh: "周配额", en: "Weekly"),
                    pct: String(format: "%.0f%%", innerFrac * 100),
                    reset: inner.map { Parsers.formatResetCountdown($0.resetTimeISO, lang: lang) } ?? "--"
                )
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func ringLegendLine(dotColor: Color, label: String, pct: String, reset: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(dotColor).frame(width: 5.5, height: 5.5)
            Text(label).font(.system(size: 10.5)).foregroundStyle(.secondary)
            Text(pct).font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
            Spacer(minLength: 2)
            Text(reset).font(.system(size: 9.5)).monospacedDigit().foregroundStyle(.tertiary)
        }
    }

    private var colabPillRow: some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(AgyPalette.amber.opacity(0.14))
                    .frame(width: 24, height: 24)
                Image(systemName: "cpu")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(AgyPalette.amber)
            }

            Text("Colab")
                .font(.system(size: 12, weight: .semibold))

            if let c = state.colabLive, c.activeAssignments > 0 {
                HStack(spacing: 3) {
                    Image(systemName: "flame.fill").font(.system(size: 8.5, weight: .bold))
                    Text(L10n.tr(lang, zh: "运行 \(c.activeAssignments) 台", en: "\(c.activeAssignments) Active"))
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(AgyPalette.coral)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 2)
                .background(AgyPalette.coral.opacity(0.12), in: Capsule(style: .continuous))
            } else {
                HStack(spacing: 3.5) {
                    Circle().fill(AgyPalette.emerald).frame(width: 5, height: 5)
                    Text(L10n.tr(lang, zh: "空闲", en: "Idle"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(AgyPalette.emerald)
                }
            }

            Spacer(minLength: 4)

            if let cu = state.colabLive?.balanceCU {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(String(format: "%.0f CU", cu))
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(AgyPalette.amber)
                    Text(String(format: "%.2f/h", state.colabLive?.usageRatePerHour ?? 0))
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                }
            } else {
                Text(L10n.tr(lang, zh: "读取中", en: "Loading"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8.5)
        .background(plateBackground(radius: 12))
        .overlay(plateBorder(radius: 12))
    }

    @ViewBuilder
    private var accountAndResourcesSection: some View {
        if let acc = state.selectedAccount {
            let summary = Parsers.computeSummary(for: acc)
            let hasSaved = webSync.hasSavedProfile(for: acc.id)
            let sharedPeer = Parsers.findSharedBillingAccount(billingId: acc.billingAccountId, excludingId: acc.id, in: state.accounts)
            let hasFreeWL = acc.workloads.contains(where: \.isAlwaysFree)
            let visibleCredits = acc.credits.filter { !(hasFreeWL && $0.kind == .gcpAlwaysFree) }

            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(acc.email.isEmpty ? acc.alias : acc.email)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                        HStack(spacing: 4) {
                            Image(systemName: hasSaved ? "lock.fill" : "key.fill")
                                .font(.system(size: 8.5))
                                .foregroundStyle(.tertiary)
                            Text("\(acc.plan)\(acc.billingAccountId.isEmpty ? "" : " · ···\(String(acc.billingAccountId.suffix(6)))")")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    Button {
                        state.syncAccountViaWeb(acc)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "bolt.fill").font(.system(size: 9.5, weight: .semibold))
                            Text(webSync.isSyncing
                                 ? L10n.tr(lang, zh: "同步中", en: "Syncing")
                                 : L10n.tr(lang, zh: "同步", en: "Sync"))
                                .font(.system(size: 11, weight: .semibold))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(webSync.isSyncing)

                    Menu {
                        AccountOptionsMenuContent(state: state, acc: acc)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }

                if let peer = sharedPeer {
                    SpecLineRow(
                        symbol: "link.circle.fill",
                        tint: AgyPalette.sapphire,
                        text: L10n.tr(lang, zh: "与「\(peer.alias)」共用结算号（总额已去重）", en: "Shared billing with \(peer.alias) (deduplicated)")
                    )
                }

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Image(systemName: "server.rack").font(.system(size: 9.5)).foregroundStyle(AgyPalette.sapphire)
                            Text(L10n.tr(lang, zh: "VPS 基建", en: "VPS Infra")).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
                        }
                        Text(String(format: "%@%.0f", summary.currencySymbol, summary.usdForVPS))
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .tracking(-0.4)
                            .foregroundStyle(AgyPalette.sapphire)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles").font(.system(size: 9.5)).foregroundStyle(AgyPalette.emerald)
                            Text("Gemini API").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
                        }
                        Text(String(format: "%@%.0f", summary.currencySymbol, summary.usdForGeminiAPI))
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .tracking(-0.4)
                            .foregroundStyle(AgyPalette.emerald)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                AccountCurrencyNotice(summary: summary, lang: lang)

                if !acc.workloads.isEmpty {
                    Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 0.75)
                    ForEach(acc.workloads) { wl in
                        inlineVPSRow(wl, account: acc, summary: summary)
                    }
                }
            }
            .padding(12)
            .background(plateBackground(radius: 14))
            .overlay(plateBorder(radius: 14))

            if Parsers.shouldRecommendPerksSkill(for: acc) {
                PerksPreludeCalloutView(
                    lang: lang,
                    compact: false,
                    onCopyInstall: { state.copySkillInstallCommand() },
                    onCopyPrompt: { state.copySkillStarterPrompt() },
                    onOpenGuide: { state.openSkillGuideRepo() }
                )
            }

            if acc.monthlyBenefitActionRequired {
                MonthlyBenefitBanner(lang: lang)
            }

            if !visibleCredits.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(visibleCredits.enumerated()), id: \.element.id) { idx, c in
                        settingsCreditRow(c)
                        if idx < visibleCredits.count - 1 {
                            Rectangle()
                                .fill(Color.primary.opacity(0.06))
                                .frame(height: 0.75)
                                .padding(.leading, 46)
                        }
                    }
                }
                .background(plateBackground(radius: 14))
                .overlay(plateBorder(radius: 14))
            }
        } else {
            EmptyAccountsCard(state: state)
        }
    }

    private func inlineVPSRow(_ wl: WorkloadItem, account: GoogleAccountRecord, summary: AccountComputedSummary) -> some View {
        let tint = wl.isAlwaysFree ? AgyPalette.emerald : AgyPalette.sapphire
        let sshCmd = wl.resolvedSSHCommand
        let ip = wl.externalIP.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 4.5) {
            HStack(spacing: 6) {
                Circle().fill(AgyPalette.emerald).frame(width: 6, height: 6)
                Text(wl.cleanDisplayName).font(.system(size: 12, weight: .semibold))
                Text(wl.resolvedRegionLabel(lang))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if !sshCmd.isEmpty {
                    quickActionPill("SSH", symbol: "terminal") {
                        state.copyText(sshCmd, toast: L10n.tr(lang, zh: "已复制：\(sshCmd)", en: "Copied: \(sshCmd)"))
                    }
                }
                if !ip.isEmpty {
                    quickActionPill("IP", symbol: "doc.on.doc") {
                        state.copyText(ip, toast: L10n.tr(lang, zh: "已复制 IP：\(ip)", en: "Copied IP: \(ip)"))
                    }
                }
            }

            HStack(spacing: 6) {
                Text(wl.resolvedSpecHeadline(lang))
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                Spacer(minLength: 4)
                if !ip.isEmpty {
                    Text(ip).font(.system(size: 10, design: .monospaced)).foregroundStyle(.tertiary)
                }
            }

            HStack(spacing: 4) {
                Image(systemName: "checkmark.shield.fill").font(.system(size: 9.5)).foregroundStyle(tint)
                Text(conciseVPSBillingLine(wl, summary: summary, lang: lang))
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .contextMenu {
            WorkloadContextMenuContent(state: state, wl: wl, account: account)
        }
    }

    private func settingsCreditRow(_ c: CreditBucket) -> some View {
        let days = Parsers.daysUntil(c.expiresAt)
        let exp = L10n.expiryBadge(days: days, kind: c.kind, lang: lang)
        let expColor: Color = (exp.level == "danger" || exp.level == "expired") ? AgyPalette.coral : (exp.level == "warn" ? AgyPalette.amber : .secondary)

        return HStack(alignment: .center, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(c.kind.tintColor.opacity(0.13))
                    .frame(width: 28, height: 28)
                Image(systemName: c.kind.symbolName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(c.kind.tintColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(compactCreditHeadline(c, lang: lang))
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                    Text(exp.text)
                        .font(.system(size: 10, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(expColor)
                }
                Text(compactCreditSubline(c, lang: lang))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 4)

            if c.kind.showsMonetaryScopePills {
                HStack(spacing: 4) {
                    ScopeBadgePill(label: "VPS", allowed: c.kind.coversVPS)
                    ScopeBadgePill(label: "API", allowed: c.kind.coversGeminiAPI)
                }
            } else {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(c.kind.unit == "USD"
                         ? String(format: "%@%.0f", c.currencySymbol, c.remaining)
                         : (c.kind.unit == "FREE" ? "$0" : "\(Int(c.remaining.rounded())) \(c.kind.unit)"))
                        .font(.system(size: 12.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(c.kind.tintColor)
                    Text(c.kind.cleanRoleTag(lang))
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func quickActionPill(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 8.5, weight: .semibold))
                Text(title).font(.system(size: 10, weight: .semibold))
            }
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2.5)
            .background(Color.primary.opacity(0.06), in: Capsule(style: .continuous))
            .overlay(Capsule(style: .continuous).strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.75))
        }
        .buttonStyle(.plain)
    }

    private func plateBackground(radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor).opacity(colorScheme == .dark ? 0.92 : 0.96))
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.16 : 0.035), radius: 3, x: 0, y: 1)
    }

    private func plateBorder(radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.065), lineWidth: 0.75)
    }
}

// MARK: - Skin B: Swiss Editorial Precision

struct EditorialSkinBodyView: View {
    @ObservedObject var state: AppState
    @ObservedObject var webSync: AccountWebSyncController
    @Environment(\.colorScheme) var colorScheme

    private var lang: AppLanguage { state.language }
    private var teal: Color { AgyPalette.editorialTeal(colorScheme) }
    private var vermilion: Color { AgyPalette.editorialRed(colorScheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let acc = state.selectedAccount {
                editorialTopLedger(acc)
            } else {
                EmptyAccountsCard(state: state).padding(.vertical, 8)
            }

            hairline
            editorialWatchDialStrip

            if let acc = state.selectedAccount {
                let summary = Parsers.computeSummary(for: acc)
                let hasFreeWL = acc.workloads.contains(where: \.isAlwaysFree)
                let visibleCredits = acc.credits.filter { !(hasFreeWL && $0.kind == .gcpAlwaysFree) }

                if !acc.workloads.isEmpty {
                    hairline
                    ForEach(acc.workloads) { wl in
                        editorialVPSBand(wl, account: acc, summary: summary)
                    }
                }

                if Parsers.shouldRecommendPerksSkill(for: acc) {
                    hairline
                    PerksPreludeCalloutView(
                        lang: lang,
                        compact: true,
                        onCopyInstall: { state.copySkillInstallCommand() },
                        onCopyPrompt: { state.copySkillStarterPrompt() },
                        onOpenGuide: { state.openSkillGuideRepo() }
                    )
                    .padding(.vertical, 10)
                }

                if acc.monthlyBenefitActionRequired {
                    hairline
                    MonthlyBenefitBanner(lang: lang).padding(.vertical, 8)
                }

                if !visibleCredits.isEmpty {
                    hairline
                    editorialCreditsLedger(visibleCredits)
                }
            }
        }
    }

    private var hairline: some View {
        Rectangle().fill(Color.primary.opacity(0.09)).frame(height: 0.75)
    }

    private func editorialTopLedger(_ acc: GoogleAccountRecord) -> some View {
        let summary = Parsers.computeSummary(for: acc)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 6) {
                Text(acc.email.isEmpty ? acc.alias : "\(acc.email) · \(acc.plan)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button {
                    state.syncAccountViaWeb(acc)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "bolt.fill").font(.system(size: 9))
                        Text(webSync.isSyncing
                             ? L10n.tr(lang, zh: "同步中", en: "Syncing")
                             : L10n.tr(lang, zh: "同步", en: "Sync"))
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.11), lineWidth: 0.75))
                }
                .buttonStyle(.plain)
                .disabled(webSync.isSyncing)

                Menu {
                    AccountOptionsMenuContent(state: state, acc: acc)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr(lang, zh: "VPS 基建", en: "VPS Infra")).font(.system(size: 10)).foregroundStyle(.secondary)
                    Text(String(format: "%@%.0f", summary.currencySymbol, summary.usdForVPS))
                        .font(.system(size: 22, weight: .bold))
                        .monospacedDigit()
                        .tracking(-0.6)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Gemini API").font(.system(size: 10)).foregroundStyle(.secondary)
                    Text(String(format: "%@%.0f", summary.currencySymbol, summary.usdForGeminiAPI))
                        .font(.system(size: 22, weight: .bold))
                        .monospacedDigit()
                        .tracking(-0.6)
                        .foregroundStyle(teal)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Colab").font(.system(size: 10)).foregroundStyle(.secondary)
                    let cu = Parsers.accountColabBalance(account: acc, live: state.colabLive)
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(String(format: "%.0f", cu))
                            .font(.system(size: 20, weight: .bold))
                            .monospacedDigit()
                            .tracking(-0.5)
                        Text("CU").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            AccountCurrencyNotice(summary: summary, lang: lang)
        }
        .padding(.vertical, 11)
    }

    private var editorialWatchDialStrip: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text(L10n.tr(lang, zh: "实时配额", en: "QUOTA"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(.secondary)
                Spacer()
                SkinSwitcherControlBar(state: state, accent: teal)
            }

            if let agy = state.agyQuota, !agy.buckets.isEmpty {
                let g5 = agy.geminiFiveHour
                let gw = agy.geminiWeekly
                let c5 = agy.thirdPartyFiveHour
                let cw = agy.thirdPartyWeekly

                HStack(spacing: 6) {
                    SwissWatchPrecisionDial(
                        fraction: g5?.remainingFraction ?? 0,
                        valueText: String(format: "%.0f%%", (g5?.remainingFraction ?? 0) * 100),
                        countdown: g5.map { Parsers.formatResetCountdown($0.resetTimeISO, lang: lang) } ?? "--",
                        label: "Gemini 5h",
                        accent: (g5?.remainingFraction ?? 1) <= 0.15 ? vermilion : teal
                    )
                    SwissWatchPrecisionDial(
                        fraction: gw?.remainingFraction ?? 0,
                        valueText: String(format: "%.0f%%", (gw?.remainingFraction ?? 0) * 100),
                        countdown: gw.map { Parsers.formatResetCountdown($0.resetTimeISO, lang: lang) } ?? "--",
                        label: L10n.tr(lang, zh: "Gemini 周", en: "Gemini Wk"),
                        accent: (gw?.remainingFraction ?? 1) <= 0.15 ? vermilion : teal
                    )
                    SwissWatchPrecisionDial(
                        fraction: c5?.remainingFraction ?? 0,
                        valueText: String(format: "%.0f%%", (c5?.remainingFraction ?? 0) * 100),
                        countdown: c5.map { Parsers.formatResetCountdown($0.resetTimeISO, lang: lang) } ?? "--",
                        label: "Claude 5h",
                        accent: (c5?.remainingFraction ?? 1) <= 0.15 ? vermilion : teal
                    )
                    SwissWatchPrecisionDial(
                        fraction: cw?.remainingFraction ?? 0,
                        valueText: String(format: "%.0f%%", (cw?.remainingFraction ?? 0) * 100),
                        countdown: cw.map { Parsers.formatResetCountdown($0.resetTimeISO, lang: lang) } ?? "--",
                        label: L10n.tr(lang, zh: "Claude 周", en: "Claude Wk"),
                        accent: (cw?.remainingFraction ?? 1) <= 0.15 ? vermilion : teal
                    )
                }
            } else {
                Text(state.agyQuota?.errorMessage ?? L10n.tr(lang, zh: "读取配额中...", en: "Loading quotas..."))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            }

            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 0.75)
                .padding(.top, 2)

            GlobalResetRadarBar(state: state, skin: .editorial)
        }
        .padding(.vertical, 11)
    }

    private func editorialVPSBand(_ wl: WorkloadItem, account: GoogleAccountRecord, summary: AccountComputedSummary) -> some View {
        let sshCmd = wl.resolvedSSHCommand
        let ip = wl.externalIP.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 5.5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Circle().fill(teal).frame(width: 5.5, height: 5.5)
                Text(wl.cleanDisplayName).font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Text(conciseVPSRightTag(wl, summary: summary, lang: lang))
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(teal)
            }

            HStack(spacing: 6) {
                Text(wl.resolvedSpecHeadline(lang))
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                Spacer()
                if !sshCmd.isEmpty {
                    editorialGhostButton("SSH", symbol: "terminal") {
                        state.copyText(sshCmd, toast: L10n.tr(lang, zh: "已复制：\(sshCmd)", en: "Copied: \(sshCmd)"))
                    }
                }
                if !ip.isEmpty {
                    editorialGhostButton("IP", symbol: "doc.on.doc") {
                        state.copyText(ip, toast: L10n.tr(lang, zh: "已复制 IP：\(ip)", en: "Copied IP: \(ip)"))
                    }
                }
            }

            HStack(spacing: 4) {
                Image(systemName: "mappin.and.ellipse").font(.system(size: 9.5)).foregroundStyle(.tertiary)
                Text("\(wl.resolvedRegionLabel(lang))\(ip.isEmpty ? "" : " · \(ip)")")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9.5)
        .background(AgyPalette.editorialBand(colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.vertical, 9)
        .contextMenu {
            WorkloadContextMenuContent(state: state, wl: wl, account: account)
        }
    }

    private func editorialCreditsLedger(_ credits: [CreditBucket]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(credits.enumerated()), id: \.element.id) { idx, c in
                let days = Parsers.daysUntil(c.expiresAt)
                let exp = L10n.expiryBadge(days: days, kind: c.kind, lang: lang)
                VStack(alignment: .leading, spacing: 4.5) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: c.kind.symbolName)
                            .font(.system(size: 10.5))
                            .foregroundStyle(c.kind == .gdpMonthlyCredit ? teal : .secondary)
                        Text(compactCreditHeadline(c, lang: lang))
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        Text("· \(exp.text)")
                            .font(.system(size: 10))
                            .monospacedDigit()
                            .foregroundStyle((exp.level == "danger" || exp.level == "expired") ? vermilion : Color.secondary.opacity(0.72))
                        Spacer(minLength: 4)
                        Text(editorialRightAmount(c))
                            .font(.system(size: 12, weight: .semibold))
                            .monospacedDigit()
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(compactCreditSubline(c, lang: lang))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 6)
                        if c.kind.showsMonetaryScopePills {
                            HStack(spacing: 6) {
                                Text("VPS \(c.kind.coversVPS ? "✓" : "×")")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(c.kind.coversVPS ? teal : vermilion)
                                Text("API \(c.kind.coversGeminiAPI ? "✓" : "×")")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(c.kind.coversGeminiAPI ? teal : vermilion)
                            }
                            .fixedSize()
                        } else {
                            Text(c.kind.cleanRoleTag(lang))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(teal)
                                .fixedSize()
                        }
                    }

                    if c.kind.unit == "USD" {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.08))
                                Capsule()
                                    .fill(c.kind == .gdpMonthlyCredit ? teal : Color.primary.opacity(0.32))
                                    .frame(width: max(4, geo.size.width * c.fraction))
                            }
                        }
                        .frame(height: 2.2)
                        .padding(.top, 2)
                    }
                }
                .padding(.vertical, 9)

                if idx < credits.count - 1 {
                    hairline
                }
            }
        }
    }

    private func editorialRightAmount(_ c: CreditBucket) -> String {
        switch c.kind.unit {
        case "USD": return String(format: "%@%.0f / %@%.0f", c.currencySymbol, c.remaining, c.currencySymbol, c.total)
        case "FREE": return "$0"
        default: return "\(Int(c.remaining.rounded())) \(c.kind.unit)"
        }
    }

    private func editorialGhostButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 8.5, weight: .semibold))
                Text(title).font(.system(size: 10, weight: .medium))
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.75))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Skin C: Liquid Glass Cockpit HUD

struct CockpitSkinBodyView: View {
    @ObservedObject var state: AppState
    @ObservedObject var webSync: AccountWebSyncController
    @Environment(\.colorScheme) var colorScheme

    private var lang: AppLanguage { state.language }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            orbitalTelemetryDock
            if let acc = state.selectedAccount {
                cockpitAllocationDeck(acc)
                cockpitWorkloadsAndCredits(acc)
            } else {
                EmptyAccountsCard(state: state)
            }
        }
    }

    private var orbitalTelemetryDock: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                HStack(spacing: 4.5) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AgyPalette.cyan)
                    Text(L10n.tr(lang, zh: "遥测", en: "HUD"))
                        .font(.system(size: 11.5, weight: .semibold))
                }
                if let cw = state.agyQuota?.thirdPartyWeekly {
                    HStack(spacing: 3.5) {
                        Circle().fill(AgyPalette.amber).frame(width: 5, height: 5)
                        Text(String(format: "Claude %@ %.0f%%", L10n.tr(lang, zh: "周", en: "Wk"), cw.remainingFraction * 100))
                            .font(.system(size: 10))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 2)
                SkinSwitcherControlBar(state: state, accent: AgyPalette.cyan)
            }

            let g5 = state.agyQuota?.geminiFiveHour
            let gw = state.agyQuota?.geminiWeekly
            let c5 = state.agyQuota?.thirdPartyFiveHour
            let colabCU = state.colabLive?.balanceCU
            let colabActive = state.colabLive?.activeAssignments ?? 0

            HStack(spacing: 6) {
                OrbitalMiniRingGauge(
                    fraction: g5?.remainingFraction ?? 0,
                    valueText: g5.map { String(format: "%.0f%%", $0.remainingFraction * 100) } ?? "--",
                    title: "Gemini 5h",
                    subtitle: g5.map { Parsers.formatResetCountdown($0.resetTimeISO, lang: lang) } ?? "--",
                    colors: [AgyPalette.emerald, AgyPalette.emeraldGlow]
                )
                OrbitalMiniRingGauge(
                    fraction: gw?.remainingFraction ?? 0,
                    valueText: gw.map { String(format: "%.0f%%", $0.remainingFraction * 100) } ?? "--",
                    title: L10n.tr(lang, zh: "Gemini 周", en: "Gemini Wk"),
                    subtitle: gw.map { Parsers.formatResetCountdown($0.resetTimeISO, lang: lang) } ?? "--",
                    colors: [AgyPalette.cyan, AgyPalette.cyanGlow]
                )
                OrbitalMiniRingGauge(
                    fraction: c5?.remainingFraction ?? 0,
                    valueText: c5.map { String(format: "%.0f%%", $0.remainingFraction * 100) } ?? "--",
                    title: "Claude 5h",
                    subtitle: c5.map { Parsers.formatResetCountdown($0.resetTimeISO, lang: lang) } ?? "--",
                    colors: [AgyPalette.coral, AgyPalette.amberGlow]
                )
                OrbitalMiniRingGauge(
                    fraction: colabCU.map { min(1.0, $0 / 2500.0) } ?? 0,
                    valueText: colabCU.map { String(format: "%.0f", $0) } ?? "--",
                    title: "Colab CU",
                    subtitle: colabActive > 0
                        ? L10n.tr(lang, zh: "\(colabActive) 运行", en: "\(colabActive) Active")
                        : L10n.tr(lang, zh: "空闲", en: "Idle"),
                    colors: [AgyPalette.amber, AgyPalette.amberGlow],
                    subtitleColor: colabActive > 0 ? AgyPalette.coral : AgyPalette.emerald
                )
            }

            Rectangle()
                .fill(Color.primary.opacity(0.07))
                .frame(height: 0.75)

            GlobalResetRadarBar(state: state, skin: .cockpit)
        }
        .padding(12)
        .background(glassBladeBackground(radius: 14))
        .overlay(glassSpecularRim(radius: 14))
    }

    private func cockpitAllocationDeck(_ acc: GoogleAccountRecord) -> some View {
        let summary = Parsers.computeSummary(for: acc)
        let infraOnly = max(0, summary.usdForVPS - summary.usdForGeminiAPI)
        let allInOne = max(0, summary.usdForGeminiAPI)
        let total = max(summary.usdForVPS, infraOnly + allInOne)
        let infraPct = total > 0 ? Int(((infraOnly / total) * 100).rounded()) : 0
        let apiPct = total > 0 ? Int(((allInOne / total) * 100).rounded()) : 0

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(acc.email.isEmpty ? acc.alias : acc.email)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(String(format: "%@%.0f", summary.currencySymbol, summary.usdForVPS))
                            .font(.system(size: 23, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .tracking(-0.5)
                        Text(acc.plan)
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                Button {
                    state.syncAccountViaWeb(acc)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "bolt.fill").font(.system(size: 9.5, weight: .semibold))
                        Text(webSync.isSyncing
                             ? L10n.tr(lang, zh: "同步中", en: "Syncing")
                             : L10n.tr(lang, zh: "同步", en: "Sync"))
                            .font(.system(size: 11, weight: .semibold))
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(webSync.isSyncing)

                Menu {
                    AccountOptionsMenuContent(state: state, acc: acc)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            ProportionalCreditBar(infraOnlyAmount: infraOnly, allInOneAmount: allInOne)

            HStack {
                Text(String(format: "%@%.0f %@ (%d%%)", summary.currencySymbol, infraOnly, L10n.tr(lang, zh: "仅基建", en: "Infra"), infraPct))
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(AgyPalette.sapphire)
                Spacer()
                Text(String(format: "%@%.0f %@ (%d%%)", summary.currencySymbol, allInOne, L10n.tr(lang, zh: "全能含API", en: "All+API"), apiPct))
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(AgyPalette.emerald)
            }
            AccountCurrencyNotice(summary: summary, lang: lang)
        }
        .padding(12)
        .background(glassBladeBackground(radius: 14))
        .overlay(glassSpecularRim(radius: 14))
    }

    @ViewBuilder
    private func cockpitWorkloadsAndCredits(_ acc: GoogleAccountRecord) -> some View {
        let summary = Parsers.computeSummary(for: acc)
        let hasFreeWL = acc.workloads.contains(where: \.isAlwaysFree)
        let visibleCredits = acc.credits.filter { !(hasFreeWL && $0.kind == .gcpAlwaysFree) }

        if Parsers.shouldRecommendPerksSkill(for: acc) {
            PerksPreludeCalloutView(
                lang: lang,
                compact: false,
                onCopyInstall: { state.copySkillInstallCommand() },
                onCopyPrompt: { state.copySkillStarterPrompt() },
                onOpenGuide: { state.openSkillGuideRepo() }
            )
        }

        if acc.monthlyBenefitActionRequired {
            MonthlyBenefitBanner(lang: lang)
        }

        ForEach(acc.workloads) { wl in
            cockpitServerBlade(wl, account: acc, summary: summary)
        }

        if !visibleCredits.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(visibleCredits.enumerated()), id: \.element.id) { idx, c in
                    cockpitCreditRow(c)
                    if idx < visibleCredits.count - 1 {
                        Rectangle()
                            .fill(Color.primary.opacity(0.07))
                            .frame(height: 0.75)
                            .padding(.horizontal, 12)
                    }
                }
            }
            .background(glassBladeBackground(radius: 14))
            .overlay(glassSpecularRim(radius: 14))
        }
    }

    private func cockpitServerBlade(_ wl: WorkloadItem, account: GoogleAccountRecord, summary: AccountComputedSummary) -> some View {
        let tint = wl.isAlwaysFree ? AgyPalette.emerald : AgyPalette.cyan
        let sshCmd = wl.resolvedSSHCommand
        let ip = wl.externalIP.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 5.5) {
            HStack(spacing: 6) {
                Circle()
                    .fill(AgyPalette.emerald)
                    .frame(width: 7, height: 7)
                    .shadow(color: AgyPalette.emerald.opacity(0.65), radius: 3)
                Text(wl.cleanDisplayName)
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer(minLength: 4)
                Text(conciseVPSRightTag(wl, summary: summary, lang: lang))
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(tint)
            }

            HStack(spacing: 6) {
                Text(wl.resolvedSpecHeadline(lang))
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 4)
                if !sshCmd.isEmpty {
                    cockpitGlassAction("SSH", symbol: "terminal") {
                        state.copyText(sshCmd, toast: L10n.tr(lang, zh: "已复制：\(sshCmd)", en: "Copied: \(sshCmd)"))
                    }
                }
                if !ip.isEmpty {
                    cockpitGlassAction("IP", symbol: "doc.on.doc") {
                        state.copyText(ip, toast: L10n.tr(lang, zh: "已复制 IP：\(ip)", en: "Copied IP: \(ip)"))
                    }
                }
            }

            HStack(spacing: 4) {
                Image(systemName: "mappin.and.ellipse").font(.system(size: 9.5)).foregroundStyle(.tertiary)
                Text("\(wl.resolvedRegionLabel(lang))\(ip.isEmpty ? "" : " · \(ip)")")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(12)
        .background(glassBladeBackground(radius: 14))
        .overlay(glassSpecularRim(radius: 14))
        .contextMenu {
            WorkloadContextMenuContent(state: state, wl: wl, account: account)
        }
    }

    private func cockpitCreditRow(_ c: CreditBucket) -> some View {
        let days = Parsers.daysUntil(c.expiresAt)
        let exp = L10n.expiryBadge(days: days, kind: c.kind, lang: lang)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(c.kind.tintColor.opacity(0.14))
                        .frame(width: 28, height: 28)
                    Image(systemName: c.kind.symbolName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(c.kind.tintColor)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(compactCreditHeadline(c, lang: lang))
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        Text(exp.text)
                            .font(.system(size: 10))
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                    }
                    Text(compactCreditSubline(c, lang: lang))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                VStack(alignment: .trailing, spacing: 3) {
                    Text(cockpitAmountText(c))
                        .font(.system(size: 12, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(c.kind.unit == "FREE" ? AgyPalette.emerald : .primary)
                    if c.kind.showsMonetaryScopePills {
                        HStack(spacing: 4) {
                            ScopeBadgePill(label: "VPS", allowed: c.kind.coversVPS)
                            ScopeBadgePill(label: "API", allowed: c.kind.coversGeminiAPI)
                        }
                    } else {
                        Text(c.kind.cleanRoleTag(lang))
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(c.kind.tintColor)
                    }
                }
            }

            if c.kind.unit == "USD" {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.08))
                        Capsule().fill(c.kind.tintColor).frame(width: max(6, geo.size.width * c.fraction))
                    }
                }
                .frame(height: 3)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func cockpitAmountText(_ c: CreditBucket) -> String {
        switch c.kind.unit {
        case "USD": return String(format: "%@%.0f / %@%.0f", c.currencySymbol, c.remaining, c.currencySymbol, c.total)
        case "FREE": return "$0"
        default: return "\(Int(c.remaining.rounded())) \(c.kind.unit)"
        }
    }

    private func cockpitGlassAction(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 8.5, weight: .semibold))
                Text(title).font(.system(size: 10, weight: .semibold))
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.055), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.10), lineWidth: 0.75))
        }
        .buttonStyle(.plain)
    }

    private func glassBladeBackground(radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(AgyPalette.cockpitSurface(colorScheme))
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.24 : 0.04), radius: 5, x: 0, y: 2)
    }

    private func glassSpecularRim(radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(
                LinearGradient(
                    colors: colorScheme == .dark
                        ? [Color.white.opacity(0.18), Color.white.opacity(0.05)]
                        : [Color.white.opacity(0.85), Color.black.opacity(0.07)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 0.85
            )
    }
}

// MARK: - Concise Bilingual Shared Helpers

private struct AccountCurrencyNotice: View {
    let summary: AccountComputedSummary
    let lang: AppLanguage

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if summary.usesEstimatedFX {
                Text(L10n.tr(lang, zh: "USD 合计与续航使用静态汇率估算，非实时汇率。", en: "USD totals and runway use estimated static FX, not live rates."))
            }
            if !summary.unconvertedCurrencies.isEmpty {
                Text(L10n.tr(lang, zh: "部分币种或汇率未知，未计入 USD 合计与续航。", en: "Unknown currencies or FX rates excluded from USD totals and runway."))
            }
        }
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private func compactCreditHeadline(_ c: CreditBucket, lang: AppLanguage) -> String {
    switch (c.kind, lang) {
    case (.gcpFreeTrial, .zh):     return String(format: "%@%.0f 新户试用", c.currencySymbol, c.total)
    case (.gcpFreeTrial, .en):     return String(format: "%@%.0f Free Trial", c.currencySymbol, c.total)
    case (.gdpMonthlyCredit, .zh): return String(format: "%@%.0f 月度全能赠金", c.currencySymbol, c.total)
    case (.gdpMonthlyCredit, .en): return String(format: "%@%.0f Monthly AI Credit", c.currencySymbol, c.total)
    case (.gcpOtherCredit, _):    return c.label.isEmpty ? c.kind.badgeTitle(lang) : c.label
    case (.colabCU, .zh):          return "Colab 算力单元"
    case (.colabCU, .en):          return "Colab Compute"
    case (.aiCredits, .zh):        return "Google Flow 积分"
    case (.aiCredits, .en):        return "Google Flow Credits"
    case (.aiStudioFree, .zh):     return "AI Studio 免费层"
    case (.aiStudioFree, .en):     return "AI Studio Free Tier"
    case (.gcpAlwaysFree, .zh):    return "美区永久免费 VPS"
    case (.gcpAlwaysFree, .en):    return "US Always Free VPS"
    }
}

private func compactCreditSubline(_ c: CreditBucket, lang: AppLanguage) -> String {
    switch (c.kind, lang) {
    case (.gcpFreeTrial, .zh):     return "11-16 起仅限 VPS 基建，不含 API"
    case (.gcpFreeTrial, .en):     return "VPS / Infra only (excludes Gemini API)"
    case (.gdpMonthlyCredit, .zh): return "12个月叠加 · 通吃 VPS + API"
    case (.gdpMonthlyCredit, .en): return "12-mo stackable · Covers VPS + API"
    case (.gcpOtherCredit, .zh):   return "适用范围待确认 · 以该笔赠金条款为准"
    case (.gcpOtherCredit, .en):   return "Scope unconfirmed · Check this grant's terms"
    case (.colabCU, .zh):          return "T4 ~1.15 · L4 ~1.94 · A100 ~12 CU/h"
    case (.colabCU, .en):          return "T4 ~1.15 · L4 ~1.94 · A100 ~12 CU/h"
    case (.aiCredits, .zh):        return "Veo 视频与 Imagen 生图（按月重置）"
    case (.aiCredits, .en):        return "Veo video & Imagen (resets monthly)"
    case (.aiStudioFree, .zh):     return "5~30 RPM · Lite 500/天 · Gemma 14.4K/天"
    case (.aiStudioFree, .en):     return "5~30 RPM · Lite 500/d · Gemma 14.4K/d"
    case (.gcpAlwaysFree, .zh):    return "e2-micro · 2C/1G/30G 标准盘 · 美区"
    case (.gcpAlwaysFree, .en):    return "e2-micro · 2C/1G/30G HDD · US Free"
    }
}

private func conciseVPSRightTag(_ wl: WorkloadItem, summary: AccountComputedSummary, lang: AppLanguage) -> String {
    if wl.isAlwaysFree {
        return L10n.tr(lang, zh: "永久 $0/月", en: "$0/mo Free")
    }
    if let runway = summary.vpsRunwayMonths {
        return lang == .zh
            ? String(format: "$%.2f/月 · 续航 %.1f月", wl.monthlyCostUSD, runway)
            : String(format: "$%.2f/mo · ~%.1f mo", wl.monthlyCostUSD, runway)
    }
    return lang == .zh
        ? String(format: "$%.2f/月", wl.monthlyCostUSD)
        : String(format: "$%.2f/mo", wl.monthlyCostUSD)
}

private func conciseVPSBillingLine(_ wl: WorkloadItem, summary: AccountComputedSummary, lang: AppLanguage) -> String {
    if wl.isAlwaysFree {
        return L10n.tr(lang, zh: "永久 $0/月 · Always Free · 2GB Swap", en: "$0/mo Forever · Always Free · 2GB Swap")
    }
    let runwayTxt = summary.vpsRunwayMonths.map {
        lang == .zh ? String(format: "续航约 %.1f月", $0) : String(format: "~%.1f mo left", $0)
    } ?? L10n.tr(lang, zh: "赠金抵扣", en: "Credit-covered")
    return lang == .zh
        ? String(format: "$%.2f/月 · 赠金包（%@）", wl.monthlyCostUSD, runwayTxt)
        : String(format: "$%.2f/mo · Credit-covered (%@)", wl.monthlyCostUSD, runwayTxt)
}

struct MonthlyBenefitBanner: View {
    let lang: AppLanguage

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "gift.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(AgyPalette.amber)
            Text(L10n.tr(lang, zh: "本月开发者赠金待领取", en: "Monthly developer credit ready to claim"))
                .font(.system(size: 11, weight: .medium))
            Spacer()
            Button(L10n.tr(lang, zh: "领取", en: "Claim")) {
                NSWorkspace.shared.open(URL(string: "https://me.developers.google.com/benefits")!)
            }
            .controlSize(.mini)
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(AgyPalette.amber.opacity(0.11)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AgyPalette.amber.opacity(0.26), lineWidth: 0.75))
    }
}

struct EmptyAccountsCard: View {
    @ObservedObject var state: AppState

    var body: some View {
        let lang = state.language
        VStack(spacing: 11) {
            Image(systemName: "person.crop.circle.badge.plus")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.secondary)
            Text(L10n.tr(lang, zh: "尚未绑定账号", en: "No Account Connected"))
                .font(.system(size: 13, weight: .semibold))
            Text(L10n.tr(
                lang,
                zh: "在纯净浏览器窗口登录一次（支持 Passkey），后续后台静默同步。",
                en: "Sign in once in an isolated browser window (Passkey ready) for silent sync."
            ))
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .lineSpacing(1.5)

            Button(L10n.tr(lang, zh: "登录 Google 账号", en: "Connect Google Account")) {
                state.addNewAccountAndLogin()
            }
            .buttonStyle(.borderedProminent)

            PerksPreludeCalloutView(
                lang: lang,
                compact: true,
                onCopyInstall: { state.copySkillInstallCommand() },
                onCopyPrompt: { state.copySkillStarterPrompt() },
                onOpenGuide: { state.openSkillGuideRepo() }
            )
        }
        .frame(maxWidth: .infinity)
        .padding(15)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))
    }
}

struct AccountOptionsMenuContent: View {
    @ObservedObject var state: AppState
    let acc: GoogleAccountRecord

    var body: some View {
        let lang = state.language
        Menu(L10n.tr(lang, zh: "订阅档位", en: "Plan Tier")) {
            Button("Ultra20x") { state.updateAccountPlan(acc, plan: "Google AI Ultra (20x)") }
            Button("Pro 5x") { state.updateAccountPlan(acc, plan: "Google AI Pro (5x)") }
            Button("DevPro ($40)") { state.updateAccountPlan(acc, plan: "Google Developer Premium") }
            Button("Free") { state.updateAccountPlan(acc, plan: "Free") }
        }
        Button(L10n.tr(lang, zh: "添加 VPS...", en: "Add VPS...")) { state.promptAddOrEditWorkload(for: acc) }
        Button(L10n.tr(lang, zh: "修改备注...", en: "Rename...")) { state.promptRenameAccount(acc) }
        Button(L10n.tr(lang, zh: "重新登录", en: "Re-authenticate")) {
            state.syncAccountViaWeb(acc, forceInteractiveLogin: true, wipeSessionFirst: true)
        }
        Divider()
        Button(L10n.tr(lang, zh: "删除账号", en: "Remove Account"), role: .destructive) {
            state.confirmAndDeleteAccount(acc)
        }
    }
}

struct WorkloadContextMenuContent: View {
    @ObservedObject var state: AppState
    let wl: WorkloadItem
    let account: GoogleAccountRecord

    var body: some View {
        let lang = state.language
        let sshCmd = wl.resolvedSSHCommand
        let ip = wl.externalIP.trimmingCharacters(in: .whitespacesAndNewlines)
        if !sshCmd.isEmpty {
            Button("\(L10n.tr(lang, zh: "复制 SSH", en: "Copy SSH")) (\(sshCmd))") {
                state.copyText(sshCmd, toast: L10n.tr(lang, zh: "已复制：\(sshCmd)", en: "Copied: \(sshCmd)"))
            }
        }
        if !ip.isEmpty {
            Button("\(L10n.tr(lang, zh: "复制 IP", en: "Copy IP")) (\(ip))") {
                state.copyText(ip, toast: L10n.tr(lang, zh: "已复制 IP：\(ip)", en: "Copied IP: \(ip)"))
            }
        }
        Divider()
        Button(L10n.tr(lang, zh: "编辑 VPS...", en: "Edit VPS...")) {
            state.promptAddOrEditWorkload(for: account, existing: wl)
        }
        Button(L10n.tr(lang, zh: "移除 VPS", en: "Remove VPS"), role: .destructive) {
            state.removeWorkload(wl.id, from: account)
        }
    }
}

// MARK: - Global Extra Reset Radar & Fun Prayer Capsule (antigravityreset.com)

struct GlobalResetRadarBar: View {
    @ObservedObject var state: AppState
    let skin: AppSkin
    @Environment(\.colorScheme) var colorScheme

    private var lang: AppLanguage { state.language }

    private var skinAccent: Color {
        switch skin {
        case .rings:     return AgyPalette.emerald
        case .editorial: return AgyPalette.editorialTeal(colorScheme)
        case .cockpit:   return AgyPalette.cyan
        }
    }

    private var prayerTint: Color {
        if skin == .editorial {
            return state.localPrayerCountThisRound > 0
                ? AgyPalette.editorialTeal(colorScheme)
                : Color.primary.opacity(0.84)
        }
        return colorScheme == .dark
            ? Color(red: 0.99, green: 0.78, blue: 0.24)
            : Color(red: 0.76, green: 0.43, blue: 0.02)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button {
                    state.toggleGlobalResetExpanded()
                } label: {
                    HStack(spacing: 5) {
                        if let snap = state.globalReset {
                            let hot = snap.isResetWindowHot()
                            Image(systemName: hot ? "flame.fill" : "bolt.horizontal.circle.fill")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(hot ? AgyPalette.amber : skinAccent)

                            Text(L10n.tr(
                                lang,
                                zh: "全员重置 \(snap.elapsedShortText(lang: .zh))",
                                en: "Global \(snap.elapsedShortText(lang: .en))"
                            ))
                            .font(.system(size: 10.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                            if let avg = snap.avgIntervalDays {
                                Text(L10n.tr(
                                    lang,
                                    zh: String(format: "· 均 %.1fd", avg),
                                    en: String(format: "· Avg %.1fd", avg)
                                ))
                                .font(.system(size: 10))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            }

                            if hot {
                                Text(L10n.tr(lang, zh: "高概率", en: "Due"))
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(AgyPalette.amber)
                                    .padding(.horizontal, 4.5)
                                    .padding(.vertical, 1)
                                    .background(AgyPalette.amber.opacity(0.14), in: Capsule(style: .continuous))
                            }

                            Image(systemName: state.isGlobalResetExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.tertiary)
                        } else {
                            Image(systemName: "bolt.horizontal.circle")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(skinAccent)
                            Text(L10n.tr(lang, zh: "全员重置雷达 (@_mohansolo)", en: "Global Reset Radar (@_mohansolo)"))
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L10n.tr(
                    lang,
                    zh: "追踪 Varun Mohan 全员额外满血重置公告（点击展开详情）",
                    en: "Tracks Varun Mohan's global extra reset posts (click for details)"
                ))

                Spacer(minLength: 4)

                prayerCapsuleButton
            }

            if state.isGlobalResetExpanded, let snap = state.globalReset {
                expandedTelemetryDrawer(snap)
            }
        }
    }

    private var prayerCapsuleButton: some View {
        let count = state.globalReset?.prayerCount ?? 0
        let countText = count > 0
            ? NumberFormatter.localizedString(from: NSNumber(value: count), number: .decimal)
            : ""
        let buttonTitle: String = {
            if countText.isEmpty {
                return L10n.tr(lang, zh: "祈祷重置", en: "Pray")
            }
            return L10n.tr(lang, zh: "祈祷 \(countText)", en: "Pray \(countText)")
        }()

        return Button {
            state.submitGlobalPrayer()
        } label: {
            HStack(spacing: 3.5) {
                Text("🙏")
                    .font(.system(size: 10))
                    .scaleEffect(state.prayerPulseActive ? 1.28 : 1.0)
                Text(buttonTitle)
                    .font(.system(size: 10, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(prayerTint)
                    .lineLimit(1)
            }
            .padding(.horizontal, 7.5)
            .padding(.vertical, 3)
            .background(prayerBackground)
            .overlay(prayerBorder)
            .scaleEffect(state.prayerPulseActive ? 1.04 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(state.isSubmittingPrayer)
        .help(L10n.tr(
            lang,
            zh: "全球一起求 Varun 全员满血重置（已祈祷本轮 \(state.localPrayerCountThisRound) 次）",
            en: "Join global community prayers for an extra reset (your prayers: \(state.localPrayerCountThisRound))"
        ))
    }

    @ViewBuilder
    private var prayerBackground: some View {
        switch skin {
        case .editorial:
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(state.localPrayerCountThisRound > 0 ? skinAccent.opacity(0.09) : Color.primary.opacity(0.035))
        case .cockpit:
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(AgyPalette.amber.opacity(colorScheme == .dark ? 0.14 : 0.10))
        case .rings:
            Capsule(style: .continuous)
                .fill(AgyPalette.amber.opacity(colorScheme == .dark ? 0.15 : 0.11))
        }
    }

    @ViewBuilder
    private var prayerBorder: some View {
        switch skin {
        case .editorial:
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(
                    state.localPrayerCountThisRound > 0 ? skinAccent.opacity(0.35) : Color.primary.opacity(0.16),
                    lineWidth: 0.75
                )
        case .cockpit:
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(AgyPalette.amber.opacity(colorScheme == .dark ? 0.34 : 0.24), lineWidth: 0.75)
        case .rings:
            Capsule(style: .continuous)
                .strokeBorder(AgyPalette.amber.opacity(colorScheme == .dark ? 0.32 : 0.24), lineWidth: 0.75)
        }
    }

    private func expandedTelemetryDrawer(_ snap: GlobalResetSnapshot) -> some View {
        let elapsedDays = snap.elapsedDays() ?? 0
        let avgDays = snap.avgIntervalDays ?? 6.5
        let lastInt = snap.lastIntervalDays ?? 0
        let hot = snap.isResetWindowHot()
        let barColor = hot ? AgyPalette.amber : skinAccent

        return VStack(alignment: .leading, spacing: 6.5) {
            // 1. Cycle progress meter vs historical average
            HStack(spacing: 4) {
                Text(L10n.tr(
                    lang,
                    zh: String(format: "距上次 %.1fd / 均隔 %.1fd", elapsedDays, avgDays),
                    en: String(format: "Elapsed %.1fd / Avg %.1fd", elapsedDays, avgDays)
                ))
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)

                Spacer(minLength: 4)

                Text(L10n.tr(
                    lang,
                    zh: String(format: "前次间隔 %.1fd · 共 %d 次", lastInt, snap.recordedCount),
                    en: String(format: "Prev %.1fd · %d logged", lastInt, snap.recordedCount)
                ))
                .font(.system(size: 9.5))
                .monospacedDigit()
                .foregroundStyle(.tertiary)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(barColor)
                        .frame(width: max(6, geo.size.width * snap.cycleProgressFraction()))
                }
            }
            .frame(height: 3)

            // 2. Latest verified @_mohansolo reset announcement
            if let latest = snap.latestEvent {
                VStack(alignment: .leading, spacing: 3.5) {
                    HStack(spacing: 5) {
                        Text("@\(latest.author)")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text(latest.formattedLocalTimestamp(lang))
                            .font(.system(size: 9.5))
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                        Text(latest.modelsBadge(lang))
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(skinAccent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(skinAccent.opacity(0.12), in: Capsule(style: .continuous))
                        Spacer(minLength: 2)
                        Button {
                            state.openLatestResetPost()
                        } label: {
                            HStack(spacing: 1.5) {
                                Text(L10n.tr(lang, zh: "原推", en: "Post"))
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 7.5, weight: .bold))
                            }
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(skinAccent)
                        }
                        .buttonStyle(.plain)
                    }

                    if !latest.compactExcerpt.isEmpty {
                        Text(latest.compactExcerpt)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .lineSpacing(1.2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 8.5)
                .padding(.vertical, 6.5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.035))
                )
            }

            // 3. Global top prayer flags + X share & Tracker site links
            HStack(spacing: 6) {
                if !snap.topCountries.isEmpty {
                    HStack(spacing: 5) {
                        ForEach(snap.topCountries.prefix(4)) { item in
                            Text("\(item.flagEmoji)\(item.count)")
                                .font(.system(size: 9.5))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                }

                Spacer(minLength: 4)

                Button {
                    state.openSharePrayerOnX()
                } label: {
                    HStack(spacing: 2) {
                        Text(L10n.tr(lang, zh: "𝕏 催更", en: "𝕏 Share"))
                    }
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)

                Text("·")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)

                Button {
                    state.openGlobalResetTracker()
                } label: {
                    HStack(spacing: 1.5) {
                        Text(L10n.tr(lang, zh: "追踪站", en: "Tracker"))
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 7.5, weight: .semibold))
                    }
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 2)
    }
}
