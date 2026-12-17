import CoreGraphics

extension Theme {
    /// "Glass & depth", the default theme. Values come from `docs/design/tokens.md` and the approved mockup.
    public static let glassAndDepth = Theme(
        id: "glass-and-depth",
        name: "Glass & depth",
        canvas: CanvasTokens(
            base: RGBA(hex: 0x07080C),
            dawn: CanvasPalette(
                name: "Dawn",
                base: RGBA(hex: 0x0B0A10),
                topLeading: RGBA(hex: 0x241226),
                topTrailing: RGBA(hex: 0x2A140F),
                bottomTrailing: RGBA(hex: 0x1E1030),
                bottomLeading: RGBA(hex: 0x121826),
                glow: RGBA(hex: 0xFF9A62)
            ),
            day: CanvasPalette(
                name: "Day",
                base: RGBA(hex: 0x080B10),
                topLeading: RGBA(hex: 0x10213A),
                topTrailing: RGBA(hex: 0x0B232C),
                bottomTrailing: RGBA(hex: 0x141833),
                bottomLeading: RGBA(hex: 0x0A2633),
                glow: RGBA(hex: 0x7FA6FF)
            ),
            dusk: CanvasPalette(
                name: "Dusk",
                base: RGBA(hex: 0x09080D),
                topLeading: RGBA(hex: 0x2A140F),
                topTrailing: RGBA(hex: 0x1E1030),
                bottomTrailing: RGBA(hex: 0x2A0F24),
                bottomLeading: RGBA(hex: 0x141833),
                glow: RGBA(hex: 0xFF7FB0)
            ),
            night: CanvasPalette(
                name: "Night",
                base: RGBA(hex: 0x07080C),
                topLeading: RGBA(hex: 0x141833),
                topTrailing: RGBA(hex: 0x1E1030),
                bottomTrailing: RGBA(hex: 0x0B232C),
                bottomLeading: RGBA(hex: 0x0A0F1E),
                glow: RGBA(hex: 0x7C74FF)
            )
        ),
        surface: SurfaceTokens(
            cardTop: .white(0.075),
            cardBottom: .white(0.048),
            raised: .white(0.09),
            inset: .black(0.25),
            heroTop: .white(0.10),
            heroBottom: .white(0.052),
            // The mockup's glow peaked at 26%; at that strength secondary text under it fell below 4.5:1.
            heroGlowOpacity: 0.10,
            // 8%, not the mockup's 10%: accent labels on a control must still reach 4.5:1 on the hero.
            control: .white(0.08),
            chip: .white(0.07),
            track: .white(0.10),
            trackHighContrast: .white(0.25),
            selection: .white(0.14),
            selectionHighContrast: .white(0.21),
            scrim: .black(0.35),
            opaque: RGBA(hex: 0x16171B),
            opaqueRaised: RGBA(hex: 0x1E1F24)
        ),
        stroke: StrokeTokens(
            hairlineTop: .white(0.10),
            hairlineBottom: .white(0.04),
            raised: .white(0.14),
            strong: .white(0.40),
            separator: .white(0.12),
            control: .white(0.06),
            highlight: .white(0.35),
            rule: .white(0.28)
        ),
        text: TextTokens(
            primary: RGBA(hex: 0xF5F5F7),
            secondary: .white(0.60),
            secondaryHighContrast: .white(0.75),
            tertiary: .white(0.45),
            tertiaryHighContrast: .white(0.62)
        ),
        status: StatusTokens(
            success: RGBA(hex: 0x4ADE80),
            warning: RGBA(hex: 0xFBBF24),
            danger: RGBA(hex: 0xFF6B6B),
            info: RGBA(hex: 0x60A5FA)
        ),
        accents: [
            .today: AccentTokens(accent: RGBA(hex: 0x93AEFF), fill: RGBA(hex: 0x3A6BF5), onFill: .white(1)),
            .assistant: AccentTokens(accent: RGBA(hex: 0xBFA3FF), fill: RGBA(hex: 0x7C4DEB), onFill: .white(1)),
            .planner: AccentTokens(accent: RGBA(hex: 0x5EDB9A), fill: RGBA(hex: 0x5EDB9A), onFill: RGBA(hex: 0x0A0B10)),
            .tasks: AccentTokens(accent: RGBA(hex: 0x64B5FF), fill: RGBA(hex: 0x0A72D9), onFill: .white(1)),
            .calendar: AccentTokens(accent: RGBA(hex: 0xFF8A80), fill: RGBA(hex: 0xD93A30), onFill: .white(1)),
            .booking: AccentTokens(accent: RGBA(hex: 0x3FD3C6), fill: RGBA(hex: 0x3FD3C6), onFill: RGBA(hex: 0x0A0B10)),
            .important: AccentTokens(
                accent: RGBA(hex: 0xFFD15C), fill: RGBA(hex: 0xFFD15C), onFill: RGBA(hex: 0x0A0B10)),
            .email: AccentTokens(accent: RGBA(hex: 0x6FCDF7), fill: RGBA(hex: 0x6FCDF7), onFill: RGBA(hex: 0x0A0B10)),
            .news: AccentTokens(accent: RGBA(hex: 0xFFA66B), fill: RGBA(hex: 0xFFA66B), onFill: RGBA(hex: 0x0A0B10)),
            .workouts: AccentTokens(
                accent: RGBA(hex: 0xC6F45A), fill: RGBA(hex: 0xC6F45A), onFill: RGBA(hex: 0x0A0B10)),
            .brain: AccentTokens(accent: RGBA(hex: 0xFF8AC6), fill: RGBA(hex: 0xD0347F), onFill: .white(1)),
            .journal: AccentTokens(accent: RGBA(hex: 0xE3AEFF), fill: RGBA(hex: 0x9B45D6), onFill: .white(1)),
            .insights: AccentTokens(
                accent: RGBA(hex: 0xF2C48D), fill: RGBA(hex: 0xF2C48D), onFill: RGBA(hex: 0x0A0B10)),
            .neutral: AccentTokens(accent: RGBA(hex: 0xC7CBD4), fill: RGBA(hex: 0x3A3C44), onFill: RGBA(hex: 0xF5F5F7)),
        ],
        radius: RadiusTokens(card: platformCardRadius, inner: 8, field: 10, chip: 6, panel: 24),
        spacing: SpacingTokens(
            xxSmall: 2,
            xSmall: 4,
            small: 8,
            medium: 12,
            large: 16,
            xLarge: 24,
            xxLarge: 32,
            cardPadding: 16,
            cardPaddingTight: 11,
            gutterCompact: 12,
            gutterRegular: 16,
            contentInsetCompact: 16,
            contentInsetRegular: 24
        ),
        metrics: platformMetrics,
        motion: MotionTokens(
            micro: 0.18,
            standard: 0.32,
            emphasized: 0.45,
            emphasizedBounce: 0.15,
            celebrate: 0.5,
            canvas: 2.0,
            reducedCrossfade: 0.2
        ),
        elevation: ElevationTokens(
            card: ShadowToken(color: .black(0.40), radius: 12, y: 8),
            raised: ShadowToken(color: .black(0.50), radius: 16, y: 16),
            hero: ShadowToken(color: .black(0.45), radius: 20, y: 16),
            accentGlow: ShadowToken(color: .white(0.38), radius: 11, y: 8),
            raisedScale: 1.02
        )
    )

    #if os(macOS)
    private static let platformCardRadius: CGFloat = 18
    private static let platformMetrics = MetricTokens(
        minimumHitTarget: 28,
        segmentHeight: 28,
        primaryButtonHeight: 38,
        miniButtonHeight: 24,
        dashboardColumnMinWidthCompact: 160,
        dashboardColumnMinWidthRegular: 230,
        dashboardRowMinHeight: 158,
        contentMaxWidth: 1400,
        readableMaxWidth: 560,
        heroSideColumnWidth: 300,
        heroSideBySideMinWidth: 680
    )
    #else
    private static let platformCardRadius: CGFloat = 20
    private static let platformMetrics = MetricTokens(
        minimumHitTarget: 44,
        segmentHeight: 32,
        primaryButtonHeight: 44,
        miniButtonHeight: 30,
        dashboardColumnMinWidthCompact: 150,
        dashboardColumnMinWidthRegular: 230,
        dashboardRowMinHeight: 150,
        contentMaxWidth: 1400,
        readableMaxWidth: 560,
        heroSideColumnWidth: 300,
        heroSideBySideMinWidth: 680
    )
    #endif
}
