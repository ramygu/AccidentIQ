import SwiftUI

struct RootView: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        ZStack {
            // MARK: - Shared Application Background Layer
            // Keep GlobeHost permanently mounted so switching tabs never tears down or re-attaches the Metal SCNView.
            Color.black.ignoresSafeArea()

            if let globe = app.globe {
                ZStack {
                    GlobeHost(controller: globe)
                        .transaction { $0.animation = nil }
                        .ignoresSafeArea()

                    // Subtle vignette keeps floating Liquid Glass panels legible over bright regions.
                    RadialGradient(
                        colors: [.clear, Color.black.opacity(0.45)],
                        center: .center,
                        startRadius: 280,
                        endRadius: 920
                    )
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                }
                .opacity(app.tab == .globe ? 1 : 0)
                .allowsHitTesting(app.tab == .globe)
                .accessibilityHidden(app.tab != .globe)
            }

            // MARK: - Foreground UI (Sidebar & Detail Screens)
            HStack(spacing: 0) {
                Sidebar(isCompact: $app.isSidebarCompact)
                    // Reserve the final width immediately. Only the sidebar lens
                    // animates; charts and the SceneKit viewport resize once.
                    .frame(width: app.isSidebarCompact ? Sidebar.compactWidth : Sidebar.expandedWidth, alignment: .leading)
                    .padding(.leading, 14)
                    .padding(.trailing, 4)
                    .padding(.top, 38)
                    .padding(.bottom, 16)
                    .zIndex(10)

                ZStack {
                    switch app.tab {
                    case .globe:
                        GlobeScreen()
                    case .compare:
                        CompareScreen()
                    case .predict:
                        PredictScreen(model: app.predictor)
                    case .insights:
                        InsightsScreen()
                    case .model:
                        ModelScreen()
                    case .video:
                        VideoScreen(model: app.video)
                    }
                }
                // Animate navigation controls locally, without fading an entire
                // live SceneKit/chart hierarchy into an offscreen surface.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            }

            if app.tab == .globe {
                HoverTooltipOverlay(hoverState: app.hoverState)
            }
        }
        // Detail screens own their backgrounds. Keep the floating sidebar's
        // surrounding area clear so its glass can sample the window backdrop.
        .background(TransparentWindowBackground())
        // One reading rhythm for every multi-line paragraph, in both scripts.
        .lineSpacing(app.lang == .ar ? 4 : 2.5)
        // No scroll bars anywhere: `.never` also overrides the system "Always show" setting
        // that `.hidden` leaves visible with a mouse attached.
        .scrollIndicators(.never, axes: [.vertical, .horizontal])
        .environment(\.layoutDirection, app.lang == .ar ? .rightToLeft : .leftToRight)
        .ignoresSafeArea()
        .overlay {
            if let error = app.loadError {
                ErrorOverlay(message: error)
            }
        }
    }
}

struct ErrorOverlay: View {
    let message: String
    var body: some View {
        ZStack {
            Color.black.opacity(0.65)
            GlassCard {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(.white)
                    Text(message)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }
            }
        }
    }
}

