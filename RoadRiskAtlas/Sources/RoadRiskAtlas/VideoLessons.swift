import SwiftUI

// MARK: - Stopping distance

/// How far a car travels before it stops: the distance covered while the driver reacts, then
/// the braking itself, which depends on how much grip the road gives.
struct StoppingDistance: Equatable {
    /// A typical time to notice, decide and reach the brake.
    static let reactionSeconds = 1.5

    enum Road: String {
        case dry, wet, snow

        init(surface: String?) {
            switch surface {
            case "wet": self = .wet
            case "snow_ice": self = .snow
            default: self = .dry
            }
        }

        /// Hard braking in m/s²: about 0.7 g on dry asphalt, 0.5 g on wet, 0.25 g on packed snow.
        var deceleration: Double {
            switch self {
            case .dry: return 7
            case .wet: return 5
            case .snow: return 2.5
            }
        }
    }

    let kmh: Int
    var road: Road = .dry

    var metresPerSecond: Double { Double(kmh) / 3.6 }
    // Whole metres, so the two parts add up to the total on screen.
    var reaction: Double { (metresPerSecond * Self.reactionSeconds).rounded() }
    var braking: Double { (metresPerSecond * metresPerSecond / (2 * road.deceleration)).rounded() }
    var total: Double { reaction + braking }
    var mph: Int { Int((Double(kmh) / 1.609).rounded()) }
}

/// Shown when the dashcam prints its own speed: what that speed means in metres.
struct StoppingDistanceSection: View {
    let distance: StoppingDistance

    private static func metres(_ value: Double) -> String {
        String(format: tr("video.stop.metres"), ltrIsolated(Fmt.number(value)))
    }

    var body: some View {
        GlassSection(
            title: String(format: tr("video.stop.title"), ltrIsolated("\(distance.kmh)"), ltrIsolated("\(distance.mph)")),
            subtitle: tr("video.stop.subtitle.\(distance.road.rawValue)")
        ) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(Self.metres(distance.total))
                        .font(Theme.Typeface.metric(30, weight: .semibold))
                        .latinTracking(-0.6)
                        .foregroundStyle(Theme.ink)
                    Text(tr("video.stop.total"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.inkSecondary)
                    Spacer(minLength: 12)
                    Text(String(format: tr("video.stop.perSecond"), Self.metres(distance.metresPerSecond)))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.inkSecondary)
                }
                GeometryReader { geo in
                    HStack(spacing: 3) {
                        Capsule().fill(Color.white.opacity(0.78))
                            .frame(width: (geo.size.width - 3) * distance.reaction / distance.total)
                        Capsule().fill(Theme.amber)
                    }
                }
                .frame(height: 8)
                HStack(spacing: 18) {
                    part(tr("video.stop.reaction"), distance.reaction, color: Color.white.opacity(0.78))
                    part(tr("video.stop.braking"), distance.braking, color: Theme.amber)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func part(_ name: String, _ value: Double, color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(name).foregroundStyle(Theme.inkSecondary)
            Text(Self.metres(value)).foregroundStyle(Theme.ink).fontWeight(.semibold)
        }
        .font(.system(size: 12))
    }
}

// MARK: - Avoiding a crash like this

/// Three things that prevent this kind of crash or soften it. Every figure names its source.
enum CrashLesson: String, CaseIterable {
    case pedestrian, motorcycle, rearEnd, laneChange, junction, headOn, rollover, single

    init(values: [String: String]) {
        if values["collision_type"] == "pedestrian_cyclist" || ["pedestrian", "cyclist"].contains(values["road_user"]) {
            self = .pedestrian
        } else if values["road_user"] == "motorcycle" || values["counterpart"] == "motorcycle" {
            self = .motorcycle
        } else if values["rollover"] == "yes" || values["collision_type"] == "rollover" {
            self = .rollover
        } else {
            switch values["collision_type"] {
            case "rear_end": self = .rearEnd
            case "sideswipe": self = .laneChange
            case "angle": self = .junction
            case "head_on": self = .headOn
            default: self = .single
            }
        }
    }

    /// Localisation keys under "lesson." with a symbol each.
    var tips: [(key: String, icon: String)] {
        switch self {
        case .pedestrian: return [("walkSpeed", "speedometer"), ("headlights", "headlight.high.beam.fill"), ("stay", "phone.fill")]
        case .motorcycle: return [("helmet", "shield.lefthalf.filled"), ("bikeJunction", "arrow.triangle.branch"), ("lookTwice", "eye.fill")]
        case .rearEnd: return [("gap", "arrow.left.and.right"), ("glance", "iphone.slash"), ("autoBrake", "exclamationmark.brakesignal")]
        case .laneChange: return [("shoulder", "arrow.left.arrow.right"), ("blindSpot", "exclamationmark.triangle.fill"), ("room", "car.2.fill")]
        case .junction: return [("lookAgain", "eye.fill"), ("clearGap", "arrow.turn.up.left"), ("belt", "shield.lefthalf.filled")]
        case .headOn: return [("overtake", "eye.fill"), ("escape", "arrow.turn.up.right"), ("belt", "shield.lefthalf.filled")]
        case .rollover: return [("inside", "shield.lefthalf.filled"), ("steer", "steeringwheel"), ("energy", "speedometer")]
        case .single: return [("belt", "shield.lefthalf.filled"), ("energy", "speedometer"), ("steer", "steeringwheel")]
        }
    }
}

struct CrashLessonsSection: View {
    let lesson: CrashLesson

    var body: some View {
        GlassSection(title: tr("video.lessons.title")) {
            VStack(spacing: 0) {
                ForEach(Array(lesson.tips.enumerated()), id: \.element.key) { index, tip in
                    if index > 0 { ListDivider() }
                    ListRow(icon: tip.icon, title: tr("lesson.\(tip.key)"), detail: tr("lesson.\(tip.key).detail"))
                }
            }
            .padding(.vertical, -6)
        }
    }
}
