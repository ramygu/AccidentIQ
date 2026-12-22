import Foundation

/// The crash clips shipped with the app, so the feature can be shown without a download.
///
/// Every clip is public domain: NHTSA crash-test footage is a work of the US government, and the
/// dashcam and police security-camera clips are published on Wikimedia Commons as public domain.
/// The `facts` are what each source states in its own title or description; the screen marks them
/// "from the source". `seen` holds what the picture plainly shows but the source does not state,
/// found by reviewing the clip frame by frame; the screen marks those "seen on review".
struct VideoExample: Identifiable, Equatable {
    /// Who published the clip: the LAPD, the Turkish traffic police (EGM), NHTSA, the 11foot8
    /// bridge channel, or its uploader on Wikimedia Commons.
    enum Origin: String { case nhtsa, commons, police, egm, elevenFoot8 }
    /// A dashcam rides in a vehicle and a body camera on an officer; a security camera or a
    /// test rig stands still.
    enum Camera: String { case dashcam, body, fixed }
    /// The library's sections, in order.
    enum Group: String, CaseIterable, Identifiable {
        case severe, dashcam, security, test

        var id: String { rawValue }
        var title: String { tr("video.group.\(rawValue)") }
        var icon: String {
            switch self {
            case .severe: return "cross.case.fill"
            case .dashcam: return "car.fill"
            case .security: return "web.camera.fill"
            case .test: return "testtube.2"
            }
        }
    }
    /// What was reported to have happened to the people in the crash (not a model output).
    enum Outcome: String {
        case fatal, severe, unhurt
        var isHarm: Bool { self != .unhurt }
    }

    let id: String
    let file: String
    let icon: String
    let origin: Origin
    let camera: Camera
    let page: URL
    let seconds: Double
    /// Year and month, when the source gives them.
    var filmed: DateComponents? = nil
    /// Model inputs the source states (CRSS codes).
    let facts: [String: String]
    var speedLimit: Int? = nil
    var vehicleAge: Int? = nil
    /// Plainly visible in the clip but not stated by the source (CRSS codes).
    var seen: [String: String] = [:]
    /// The source names a highway or freeway: its limit is then taken as 65 mph, the same value
    /// the analyzer gives a road it recognises as one.
    var isHighway = false
    var outcome: Outcome? = nil
    /// The impact time found by reviewing the clip, where the detector misses it (seconds).
    var reviewedImpact: Double? = nil

    var title: String { tr("video.example.\(id)") }
    /// What the source says, in a sentence.
    var sourceNote: String { tr("video.example.\(id).note") }
    /// Where it was filmed, when the source states it.
    var place: String? {
        let key = "video.example.\(id).place"
        let text = tr(key)
        return text == key ? nil : text
    }
    var credit: String {
        // Commons clips differ in the kind of camera; every other publisher has one.
        tr("video.credit.\(origin.rawValue)" + (origin == .commons ? ".\(camera.rawValue)" : ""))
    }
    var licence: String { tr("video.licence.\(origin.rawValue)") }
    var group: Group {
        if origin == .nhtsa { return .test }
        if outcome?.isHarm == true { return .severe }
        return camera == .fixed ? .security : .dashcam
    }

    /// Known for bundled clips: traffic coming toward a security camera otherwise reads as a
    /// dashcam driving forward.
    var hasFixedCamera: Bool { camera == .fixed }

    /// "Jul 2024" in the app's language, with Latin digits as everywhere else.
    var filmedText: String? {
        guard let filmed, let date = Calendar(identifier: .gregorian).date(from: filmed) else { return nil }
        let locale = Locale(identifier: AppLanguage.current == .ar ? "ar@numbers=latn" : "en_US")
        return date.formatted(Date.FormatStyle(locale: locale).month(.abbreviated).year())
    }

    var url: URL? { VideoExample.directory?.appendingPathComponent(file) }

    static let all: [VideoExample] = [
        // Police security cameras, published by the LAPD to find drivers who fled.
        VideoExample(
            id: "nightPedestrian", file: "cctv_fatal_suv_pedestrian.mp4", icon: "figure.walk", origin: .police, camera: .fixed,
            page: commons("Fatal_Hit_and_Run_Traffic_Collision_NR24134dm.webm"),
            seconds: 7.6, filmed: month(2024, 4),
            facts: ["region": "west"],
            seen: ["road_user": "pedestrian", "person_role": "non_motorist", "collision_type": "pedestrian_cyclist",
                   "vehicles_involved": "1", "light": "dark_lit", "hour": "0", "day_of_week": "1"],
            outcome: .fatal),
        VideoExample(
            id: "fallenPedestrian", file: "cctv_fatal_fallen_pedestrian.mp4", icon: "figure.fall", origin: .police, camera: .fixed,
            page: commons("Pedestrian_killed_in_Hit_and_Run_Traffic_Collision_NR24121ktdm.webm"),
            seconds: 9.8, filmed: month(2024, 4),
            facts: ["road_user": "pedestrian", "person_role": "non_motorist", "collision_type": "pedestrian_cyclist",
                    "counterpart": "car", "vehicles_involved": "1", "junction": "intersection", "sex": "male",
                    "region": "west", "hour": "21", "day_of_week": "1"],
            seen: ["light": "dark_lit"],
            outcome: .fatal),
        VideoExample(
            id: "sedanPedestrian", file: "cctv_severe_pedestrian.mp4", icon: "figure.walk", origin: .police, camera: .fixed,
            page: commons("Severe_Hit_and_Run_Traffic_Collision_Involving_a_Pedestrian.webm"),
            seconds: 13, filmed: month(2024, 7),
            facts: ["road_user": "pedestrian", "person_role": "non_motorist", "collision_type": "pedestrian_cyclist",
                    "counterpart": "car", "vehicles_involved": "1", "region": "west", "hour": "16", "day_of_week": "4"],
            outcome: .severe, reviewedImpact: 7.05),
        VideoExample(
            id: "turningCar", file: "cctv_severe_turning_car.mp4", icon: "figure.walk", origin: .police, camera: .fixed,
            page: commons("Hit_and_Run_Leaves_One_Severely_Injured_-_NR24259dc.webm"),
            seconds: 10.6, filmed: month(2024, 9),
            facts: ["road_user": "pedestrian", "person_role": "non_motorist", "collision_type": "pedestrian_cyclist",
                    "counterpart": "car", "vehicles_involved": "1", "junction": "intersection", "sex": "female",
                    "age_group": "45_64", "region": "west", "hour": "17", "day_of_week": "6"],
            seen: ["light": "daylight"],
            outcome: .severe, reviewedImpact: 4.35),
        VideoExample(
            id: "towTruckRamp", file: "bodycam_tow_truck_ramp.mp4", icon: "arrow.up.forward", origin: .commons, camera: .body,
            page: commons("Car_Launches_Off_Tow_Truck_Ramp_in_Lowndes_County,_Georgia.webm"),
            seconds: 10, filmed: month(2023, 5),
            facts: ["road_user": "car", "person_role": "driver", "rollover": "yes", "sex": "female", "age_group": "15_24",
                    "region": "south", "day_of_week": "4"],
            seen: ["collision_type": "parked_vehicle", "impact_point": "front", "counterpart": "heavy",
                   "trafficway": "divided", "hour": "11", "light": "daylight"],
            isHighway: true, outcome: .severe, reviewedImpact: 3.55),
        VideoExample(
            id: "rearEndTruck", file: "dashcam_rear_end_truck.mp4", icon: "truck.box.fill", origin: .commons, camera: .dashcam,
            page: commons("The_speeding_car_rear-ended_into_the_truck_in_front,_and_the_front_hood_was_blown_open.webm"),
            seconds: 12, filmed: month(2024, 9),
            facts: ["collision_type": "rear_end", "impact_point": "front", "road_user": "car", "counterpart": "heavy",
                    "vehicles_involved": "2"]),
        VideoExample(
            id: "laneChange", file: "dashcam_lane_change.mp4", icon: "arrow.left.arrow.right", origin: .commons, camera: .dashcam,
            page: commons("The_van_in_front_suddenly_changed_lanes_and_caused_the_vehicle_to_rear-end_collision.webm"),
            seconds: 10, filmed: month(2025, 1),
            facts: ["collision_type": "rear_end", "impact_point": "front", "counterpart": "light_truck",
                    "vehicles_involved": "2"]),
        VideoExample(
            id: "pileup", file: "dashcam_highway_pileup.mp4", icon: "car.2.fill", origin: .commons, camera: .dashcam,
            page: commons("Multiple_cars_rear-end_collision_on_highway.webm"),
            seconds: 13, filmed: month(2024, 10),
            facts: ["collision_type": "rear_end", "counterpart": "car", "vehicles_involved": "3_plus"]),
        VideoExample(
            id: "motorcycleVan", file: "dashcam_motorcycle_van.mp4", icon: "motorcycle", origin: .commons, camera: .dashcam,
            page: commons("Speeding_electric_motorcycle_crashes_into_silver-gray_van.webm"),
            seconds: 8, filmed: month(2024, 7),
            facts: ["road_user": "motorcycle", "counterpart": "light_truck", "vehicles_involved": "2"]),
        VideoExample(
            id: "looseWheel", file: "dashcam_wheel_launch.mp4", icon: "arrow.up.forward", origin: .commons, camera: .dashcam,
            page: commons("INSANE_Car_Crash_caught_on_TeslaCam-_Kia_Soul_flying_through_air!.webm"),
            seconds: 13, filmed: month(2023, 3),
            facts: ["road_user": "car", "region": "west", "day_of_week": "6"],
            seen: ["collision_type": "rollover", "rollover": "yes", "counterpart": "none", "vehicles_involved": "1",
                   "trafficway": "divided"],
            isHighway: true, outcome: .unhurt, reviewedImpact: 5.9),
        VideoExample(
            id: "hitAndRunRollover", file: "dashcam_hit_and_run_rollover.mp4", icon: "arrow.triangle.2.circlepath", origin: .commons, camera: .dashcam,
            page: commons("Dangerous_Hit_and_Run_Driver_causes_car_to_roll_over_multiple_times_in_Virginia.webm"),
            seconds: 8.6, filmed: month(2025, 11),
            facts: ["road_user": "car", "rollover": "yes", "vehicles_involved": "2", "region": "south"],
            seen: ["collision_type": "sideswipe", "impact_point": "left", "counterpart": "heavy", "trafficway": "divided"],
            outcome: .unhurt, reviewedImpact: 1.85),
        VideoExample(
            id: "snowTruck", file: "dashcam_snow_truck.mp4", icon: "snowflake", origin: .commons, camera: .dashcam,
            page: commons("400_SB_Crash.webm"),
            seconds: 10.8, filmed: month(2026, 1),
            facts: [:],
            seen: ["road_user": "car", "counterpart": "heavy", "collision_type": "rear_end", "impact_point": "front",
                   "weather": "snow_sleet", "surface": "snow_ice", "trafficway": "divided"],
            isHighway: true, reviewedImpact: 6.3),
        VideoExample(
            id: "crosswalkTurn", file: "dashcam_crosswalk.mp4", icon: "figure.walk", origin: .commons, camera: .dashcam,
            page: commons("The_car_hit_the_woman_crossing_the_zebra_crossing_and_the_white_car_on_the_left_at_the_exit_of_the_roundabout_at_the_same_time.webm"),
            seconds: 8.6, filmed: month(2024, 7),
            facts: ["road_user": "pedestrian", "person_role": "non_motorist", "collision_type": "pedestrian_cyclist",
                    "counterpart": "car", "vehicles_involved": "2", "sex": "female", "day_of_week": "4"],
            seen: ["hour": "8", "light": "daylight"], reviewedImpact: 6.6),
        VideoExample(
            id: "exitDivider", file: "dashcam_exit_divider.mp4", icon: "arrow.triangle.branch", origin: .commons, camera: .dashcam,
            page: commons("White_cars_hit_the_lane_divider_at_high_speed_on_the_highway.webm"),
            seconds: 8.6, filmed: month(2025, 2),
            facts: ["collision_type": "fixed_object", "road_user": "car"],
            seen: ["impact_point": "front", "counterpart": "none", "vehicles_involved": "1", "junction": "interchange",
                   "trafficway": "divided"],
            reviewedImpact: 3.9),
        VideoExample(
            id: "policeStop", file: "dashcam_police_stop.mp4", icon: "light.beacon.max.fill", origin: .commons, camera: .dashcam,
            page: commons("Officer_Asks_Lady_To_Step_To_Roadside_Seconds_Before_Crash_-_2000.webm"),
            seconds: 11, filmed: month(2000, 5),
            facts: ["road_user": "van", "counterpart": "car", "region": "south", "day_of_week": "6"],
            seen: ["collision_type": "parked_vehicle", "impact_point": "front", "vehicles_involved": "2", "hour": "15",
                   "light": "daylight"],
            reviewedImpact: 5.8),
        // Security cameras.
        VideoExample(
            id: "motorcycleJunction", file: "cctv_motorcycle_junction.mp4", icon: "motorcycle", origin: .egm, camera: .fixed,
            page: commons("EGM_TEMMUZ_2022_Kaza_1.webm"),
            seconds: 8.4, filmed: month(2022, 7),
            facts: [:],
            seen: ["road_user": "motorcycle", "counterpart": "car", "vehicles_involved": "2", "collision_type": "angle",
                   "junction": "intersection", "light": "dark_lit"]),
        VideoExample(
            id: "lowBridge", file: "cctv_truck_low_bridge.mp4", icon: "truck.box.fill", origin: .elevenFoot8, camera: .fixed,
            page: commons("Boxtruck_carnage_on_Friday_the_13th_at_the_11foot8_bridge.webm"),
            seconds: 10.2, filmed: month(2019, 9),
            facts: ["road_user": "large_truck", "collision_type": "fixed_object", "counterpart": "none",
                    "vehicles_involved": "1", "region": "south", "day_of_week": "6"],
            seen: ["impact_point": "top_under", "hour": "9", "light": "daylight"], reviewedImpact: 3.45),
        VideoExample(
            id: "vanBuilding", file: "cctv_van_building.mp4", icon: "building.2.fill", origin: .commons, camera: .fixed,
            page: commons("The_van_crashed_into_the_building.webm"),
            seconds: 9, filmed: month(2025, 2),
            facts: ["road_user": "van", "collision_type": "fixed_object", "counterpart": "none", "vehicles_involved": "1",
                    "day_of_week": "1"],
            seen: ["impact_point": "front", "hour": "11", "light": "daylight"], reviewedImpact: 2.45),
        VideoExample(
            id: "frontalBarrier", file: "nhtsa_frontal_barrier.mp4", icon: "car.side.rear.and.collision.and.car.side.front", origin: .nhtsa, camera: .fixed,
            page: commons("NHTSA_Crash_Test_of_the_2006_Honda_Ridgeline.ogv"),
            seconds: 6.3,
            facts: ["road_user": "pickup", "collision_type": "fixed_object", "impact_point": "front",
                    "counterpart": "none", "vehicles_involved": "1", "person_role": "driver", "protection": "belt"],
            speedLimit: 35, vehicleAge: 0),
    ]

    private static func month(_ year: Int, _ month: Int) -> DateComponents {
        DateComponents(year: year, month: month, day: 1)
    }

    private static func commons(_ file: String) -> URL {
        URL(string: "https://commons.wikimedia.org/wiki/File:" + file)!
    }

    /// The bundled clips: next to the app's resources, else the source tree (swift run).
    static let directory: URL? = {
        var candidates: [URL] = []
        if let env = ProcessInfo.processInfo.environment["RRA_VIDEOS"] {
            candidates.append(URL(fileURLWithPath: env, isDirectory: true))
        }
        if let res = Bundle.main.resourceURL {
            candidates.append(res.appendingPathComponent("videos", isDirectory: true))
        }
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        candidates.append(source.appendingPathComponent("Resources/videos", isDirectory: true))
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }()
}
