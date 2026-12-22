import Foundation
import os

// MARK: - Ready-made scenarios
//
// The Predict screen offers only these scenarios; there is no manual editor. Each one lists
// every input that differs from `PredictorModel.defaults`, so it is a complete, coherent CRSS
// person record (a pedestrian never wears a seat belt). PredictorModelTests checks every code.

extension PredictorModel {
    /// Sections of the scenario list, in display order.
    enum PresetGroup: String, CaseIterable, Identifiable {
        case everyday, conditions, highway, vulnerable, occupants, heavy

        var id: String { rawValue }
        var title: String { tr("presetGroup." + rawValue) }

        var icon: String {
            switch self {
            case .everyday: return "calendar"
            case .conditions: return "cloud.moon.fill"
            case .highway: return "road.lanes"
            case .vulnerable: return "figure.walk"
            case .occupants: return "person.2.fill"
            case .heavy: return "truck.box.fill"
            }
        }
    }

    struct Preset: Identifiable {
        let id: String
        let group: PresetGroup
        let icon: String
        let values: [String: String]
        let speed: Int
        let hour: Int
        let vehicleAge: Int

        var title: String { tr("preset." + id) }
    }

    /// The scenario's 21 categorical inputs: its own values over the defaults.
    static func resolvedValues(_ preset: Preset) -> [String: String] {
        defaults.merging(preset.values) { _, preset in preset }
    }

    /// Shared inputs of a person outside any vehicle (pedestrian or cyclist).
    private static let nonMotorist: [String: String] = [
        "collision_type": "pedestrian_cyclist", "vehicles_involved": "1", "person_role": "non_motorist",
        "protection": "not_applicable", "airbag": "not_applicable", "ejection": "not_applicable",
    ]

    private static func walking(_ values: [String: String]) -> [String: String] {
        nonMotorist.merging(values) { _, own in own }
    }

    /// The first scenario is the defaults themselves, so the screen always opens on a list entry.
    static let presets: [Preset] = [
        // Everyday crashes
        Preset(id: "cityIntersection", group: .everyday, icon: "car.fill", values: [:],
               speed: 35, hour: 17, vehicleAge: 8),
        Preset(id: "rushHourRearEnd", group: .everyday, icon: "car.2.fill",
               values: ["region": "midwest", "collision_type": "rear_end", "impact_point": "rear", "sex": "female"],
               speed: 35, hour: 17, vehicleAge: 5),
        Preset(id: "parkingBump", group: .everyday, icon: "parkingsign",
               values: ["region": "west", "day_of_week": "7", "junction": "driveway",
                        "collision_type": "parked_vehicle", "sex": "female"],
               speed: 15, hour: 12, vehicleAge: 6),
        Preset(id: "driverSideTBone", group: .everyday, icon: "car.side.rear.and.collision.and.car.side.front",
               values: ["region": "northeast", "day_of_week": "6", "light": "dark_lit", "impact_point": "left",
                        "counterpart": "light_truck", "airbag": "deployed"],
               speed: 45, hour: 21, vehicleAge: 11),
        Preset(id: "laneChangeSideswipe", group: .everyday, icon: "road.lanes",
               values: ["day_of_week": "2", "junction": "non_junction", "trafficway": "divided", "road_user": "suv",
                        "collision_type": "sideswipe", "impact_point": "right"],
               speed: 55, hour: 8, vehicleAge: 3),

        // Night & weather
        Preset(id: "teenTree", group: .conditions, icon: "tree.fill",
               values: ["region": "midwest", "urbanicity": "rural", "day_of_week": "7", "light": "dark_unlit",
                        "alignment": "curve", "junction": "non_junction", "counterpart": "none",
                        "collision_type": "fixed_object", "vehicles_involved": "1", "age_group": "15_24",
                        "airbag": "deployed"],
               speed: 45, hour: 1, vehicleAge: 15),
        Preset(id: "nightHeadOn", group: .conditions, icon: "moon.stars.fill",
               values: ["urbanicity": "rural", "day_of_week": "7", "light": "dark_unlit", "junction": "non_junction",
                        "road_user": "pickup", "collision_type": "head_on", "protection": "none",
                        "airbag": "deployed"],
               speed: 55, hour: 2, vehicleAge: 16),
        Preset(id: "rainyCurve", group: .conditions, icon: "cloud.rain.fill",
               values: ["weather": "rain", "surface": "wet", "alignment": "curve", "junction": "non_junction",
                        "trafficway": "divided", "counterpart": "none", "collision_type": "fixed_object",
                        "vehicles_involved": "1", "airbag": "deployed"],
               speed: 55, hour: 14, vehicleAge: 7),
        Preset(id: "foggyPileup", group: .conditions, icon: "cloud.fog.fill",
               values: ["urbanicity": "rural", "light": "dawn_dusk", "weather": "fog", "junction": "non_junction",
                        "trafficway": "divided", "road_user": "pickup", "counterpart": "light_truck",
                        "collision_type": "rear_end", "vehicles_involved": "3_plus", "airbag": "deployed"],
               speed: 65, hour: 6, vehicleAge: 10),
        Preset(id: "icyCommute", group: .conditions, icon: "snowflake",
               values: ["region": "northeast", "urbanicity": "rural", "weather": "snow_sleet", "surface": "snow_ice",
                        "alignment": "curve", "junction": "non_junction", "trafficway": "divided",
                        "road_user": "pickup", "counterpart": "light_truck", "collision_type": "sideswipe",
                        "impact_point": "left", "age_group": "45_64"],
               speed: 55, hour: 7, vehicleAge: 9),
        Preset(id: "blackIceRollover", group: .conditions, icon: "thermometer.snowflake",
               values: ["region": "midwest", "urbanicity": "rural", "light": "dark_unlit", "weather": "snow_sleet",
                        "surface": "snow_ice", "junction": "non_junction", "trafficway": "divided",
                        "road_user": "suv", "counterpart": "none", "collision_type": "rollover",
                        "impact_point": "top_under", "rollover": "yes", "vehicles_involved": "1",
                        "airbag": "deployed"],
               speed: 65, hour: 22, vehicleAge: 6),

        // Highways & rural roads
        Preset(id: "unbeltedRollover", group: .highway, icon: "arrow.triangle.2.circlepath",
               values: ["region": "west", "urbanicity": "rural", "day_of_week": "7", "light": "dark_unlit",
                        "alignment": "curve", "junction": "non_junction", "road_user": "suv", "counterpart": "none",
                        "collision_type": "rollover", "impact_point": "top_under", "rollover": "yes",
                        "vehicles_involved": "1", "age_group": "15_24", "protection": "none", "ejection": "ejected"],
               speed: 65, hour: 2, vehicleAge: 14),
        Preset(id: "headOnHighway", group: .highway, icon: "arrow.left.and.right",
               values: ["urbanicity": "rural", "alignment": "curve", "junction": "non_junction",
                        "counterpart": "light_truck", "collision_type": "head_on", "airbag": "deployed",
                        "age_group": "45_64", "sex": "female"],
               speed: 55, hour: 16, vehicleAge: 10),
        Preset(id: "ruralCrossroads", group: .highway, icon: "signpost.right.fill",
               values: ["region": "midwest", "urbanicity": "rural", "road_user": "pickup",
                        "counterpart": "light_truck", "impact_point": "left", "airbag": "deployed"],
               speed: 55, hour: 16, vehicleAge: 13),
        Preset(id: "rampMerge", group: .highway, icon: "arrow.triangle.merge",
               values: ["region": "west", "day_of_week": "5", "junction": "interchange", "trafficway": "ramp",
                        "counterpart": "light_truck", "collision_type": "sideswipe", "impact_point": "left"],
               speed: 55, hour: 8, vehicleAge: 4),
        Preset(id: "barrierHighSpeed", group: .highway, icon: "speedometer",
               values: ["region": "west", "urbanicity": "rural", "day_of_week": "1", "junction": "non_junction",
                        "trafficway": "divided", "counterpart": "none", "collision_type": "fixed_object",
                        "vehicles_involved": "1", "airbag": "deployed"],
               speed: 75, hour: 15, vehicleAge: 5),

        // Pedestrians & riders
        Preset(id: "nightPedestrian", group: .vulnerable, icon: "figure.walk",
               values: walking(["region": "northeast", "light": "dark_lit", "weather": "rain", "surface": "wet",
                                "road_user": "pedestrian", "counterpart": "light_truck", "age_group": "65_74",
                                "sex": "female"]),
               speed: 25, hour: 19, vehicleAge: 6),
        Preset(id: "childPedestrian", group: .vulnerable, icon: "figure.child",
               values: walking(["junction": "non_junction", "road_user": "pedestrian", "age_group": "0_14"]),
               speed: 25, hour: 15, vehicleAge: 8),
        Preset(id: "seniorPedestrian", group: .vulnerable, icon: "figure.walk.motion",
               values: walking(["region": "northeast", "day_of_week": "3", "road_user": "pedestrian",
                                "counterpart": "light_truck", "age_group": "75_plus", "sex": "female"]),
               speed: 35, hour: 10, vehicleAge: 5),
        Preset(id: "highwayPedestrian", group: .vulnerable, icon: "figure.walk.diamond.fill",
               values: walking(["day_of_week": "7", "light": "dark_unlit", "junction": "non_junction",
                                "trafficway": "divided", "road_user": "pedestrian"]),
               speed: 65, hour: 23, vehicleAge: 9),
        Preset(id: "cyclistDusk", group: .vulnerable, icon: "bicycle.circle.fill",
               values: walking(["region": "west", "light": "dawn_dusk", "road_user": "cyclist", "age_group": "45_64"]),
               speed: 35, hour: 19, vehicleAge: 7),
        Preset(id: "ruralCyclist", group: .vulnerable, icon: "bicycle",
               values: walking(["urbanicity": "rural", "day_of_week": "7", "junction": "non_junction",
                                "road_user": "cyclist", "counterpart": "light_truck"]),
               speed: 55, hour: 10, vehicleAge: 9),
        Preset(id: "noHelmetRider", group: .vulnerable, icon: "motorcycle",
               values: ["region": "west", "trafficway": "divided", "road_user": "motorcycle",
                        "protection": "no_helmet", "ejection": "not_applicable"],
               speed: 45, hour: 18, vehicleAge: 7),
        Preset(id: "helmetedRider", group: .vulnerable, icon: "road.lanes.curved.right",
               values: ["urbanicity": "rural", "day_of_week": "1", "junction": "non_junction", "trafficway": "divided",
                        "road_user": "motorcycle", "collision_type": "rear_end", "protection": "helmet",
                        "ejection": "not_applicable"],
               speed: 65, hour: 14, vehicleAge: 4),

        // Passengers & ages
        Preset(id: "childBackSeat", group: .occupants, icon: "figure.and.child.holdinghands",
               values: ["weather": "rain", "surface": "wet", "trafficway": "divided", "road_user": "suv",
                        "impact_point": "right", "person_role": "rear_passenger", "age_group": "0_14",
                        "sex": "female", "protection": "child_seat"],
               speed: 45, hour: 15, vehicleAge: 4),
        Preset(id: "unrestrainedChild", group: .occupants, icon: "figure.child.circle.fill",
               values: ["urbanicity": "rural", "road_user": "van", "counterpart": "light_truck", "impact_point": "left",
                        "person_role": "rear_passenger", "age_group": "0_14", "protection": "none"],
               speed: 55, hour: 18, vehicleAge: 14),
        Preset(id: "teenPassenger", group: .occupants, icon: "person.2.fill",
               values: ["day_of_week": "6", "light": "dark_lit", "junction": "non_junction", "counterpart": "none",
                        "collision_type": "fixed_object", "vehicles_involved": "1", "person_role": "front_passenger",
                        "age_group": "15_24", "protection": "none", "airbag": "deployed"],
               speed: 45, hour: 23, vehicleAge: 12),
        Preset(id: "seniorLeftTurn", group: .occupants, icon: "arrow.turn.up.left",
               values: ["region": "midwest", "day_of_week": "3", "counterpart": "light_truck", "impact_point": "right",
                        "age_group": "75_plus", "sex": "female", "airbag": "deployed"],
               speed: 45, hour: 11, vehicleAge: 12),
        Preset(id: "pickupBedRider", group: .occupants, icon: "figure.fall",
               values: ["urbanicity": "rural", "alignment": "curve", "junction": "non_junction", "road_user": "pickup",
                        "counterpart": "none", "collision_type": "rollover", "impact_point": "top_under",
                        "rollover": "yes", "vehicles_involved": "1", "person_role": "other_occupant",
                        "age_group": "15_24", "protection": "none", "ejection": "ejected"],
               speed: 45, hour: 16, vehicleAge: 18),

        // Trucks & buses
        Preset(id: "truckInterstate", group: .heavy, icon: "truck.box.fill",
               values: ["urbanicity": "rural", "light": "dark_unlit", "junction": "non_junction",
                        "trafficway": "divided", "counterpart": "heavy", "collision_type": "rear_end",
                        "impact_point": "rear", "airbag": "deployed", "age_group": "45_64"],
               speed: 70, hour: 3, vehicleAge: 9),
        Preset(id: "carVsSemi", group: .heavy, icon: "box.truck.fill",
               values: ["urbanicity": "rural", "light": "dawn_dusk", "counterpart": "heavy", "airbag": "deployed"],
               speed: 55, hour: 20, vehicleAge: 10),
        Preset(id: "truckRollover", group: .heavy, icon: "hazardsign.fill",
               values: ["region": "midwest", "alignment": "curve", "junction": "interchange", "trafficway": "ramp",
                        "road_user": "large_truck", "counterpart": "none", "collision_type": "rollover",
                        "impact_point": "top_under", "rollover": "yes", "vehicles_involved": "1",
                        "age_group": "45_64"],
               speed: 45, hour: 5, vehicleAge: 9),
        Preset(id: "busPassenger", group: .heavy, icon: "bus.fill",
               values: ["region": "northeast", "road_user": "bus", "impact_point": "right",
                        "person_role": "other_occupant", "age_group": "65_74", "sex": "female", "protection": "none"],
               speed: 25, hour: 8, vehicleAge: 10),
        Preset(id: "schoolBus", group: .heavy, icon: "graduationcap.fill",
               values: ["region": "midwest", "urbanicity": "rural", "day_of_week": "2", "road_user": "bus",
                        "counterpart": "light_truck", "collision_type": "rear_end", "impact_point": "rear",
                        "person_role": "rear_passenger", "age_group": "0_14", "protection": "none"],
               speed: 45, hour: 7, vehicleAge: 6),
    ]

    static func presets(in group: PresetGroup) -> [Preset] {
        presets.filter { $0.group == group }
    }

    // MARK: Coherence rules (checked against every preset in the tests)

    /// Which protection inputs make sense: none (pedestrian, cyclist), helmet, or belt and airbag.
    enum Kind { case nonMotorist, motorcycle, enclosed }

    static func kind(of roadUser: String) -> Kind {
        switch roadUser {
        case "pedestrian", "cyclist": return .nonMotorist
        case "motorcycle": return .motorcycle
        default: return .enclosed
        }
    }

    /// Options that occur together with this road user in CRSS; nil means every option.
    static func allowed(_ feature: String, roadUser: String) -> Set<String>? {
        switch (feature, kind(of: roadUser)) {
        case ("person_role", .nonMotorist): return ["non_motorist"]
        case ("person_role", .motorcycle): return ["driver", "rear_passenger"]
        case ("person_role", .enclosed): return ["driver", "front_passenger", "rear_passenger", "other_occupant"]
        case ("protection", .nonMotorist), ("airbag", .nonMotorist), ("ejection", .nonMotorist),
             ("ejection", .motorcycle):
            return ["not_applicable"]
        case ("protection", .motorcycle): return ["helmet", "no_helmet"]
        case ("protection", .enclosed): return ["belt", "child_seat", "none"]
        case ("airbag", .motorcycle): return ["not_deployed"]
        case ("airbag", .enclosed): return ["deployed", "not_deployed"]
        case ("ejection", .enclosed): return ["not_ejected", "ejected"]
        default: return nil
        }
    }
}

extension Strings {
    static let presets: [String: (String, String)] = [
        "predict.scenarios": ("السيناريوهات", "Scenarios"),
        "predict.scenarios.subtitle": ("حوادث أمريكية جاهزة. الرقم هو احتمال إصابة خطيرة أو مميتة.", "Ready-made US crashes. Each figure is the chance of a serious or fatal injury."),
        "scenario.riskA11y": ("%@ احتمال إصابة خطيرة أو مميتة", "%@ chance of a serious or fatal injury"),

        // Short road-user names for the list rows
        "scenario.user.car": ("سيارة", "Car"),
        "scenario.user.suv": ("SUV", "SUV"),
        "scenario.user.van": ("فان", "Van"),
        "scenario.user.pickup": ("بيك أب", "Pickup"),
        "scenario.user.large_truck": ("شاحنة", "Truck"),
        "scenario.user.bus": ("حافلة", "Bus"),
        "scenario.user.motorcycle": ("دراجة نارية", "Motorcycle"),
        "scenario.user.pedestrian": ("مُشاة", "Pedestrian"),
        "scenario.user.cyclist": ("دراجة هوائية", "Cyclist"),

        "presetGroup.everyday": ("حوادث يومية", "Everyday crashes"),
        "presetGroup.conditions": ("الليل والطقس", "Night & weather"),
        "presetGroup.highway": ("الطرق السريعة والريفية", "Highways & rural roads"),
        "presetGroup.vulnerable": ("المشاة والدراجون", "Pedestrians & riders"),
        "presetGroup.occupants": ("الركاب والأعمار", "Passengers & ages"),
        "presetGroup.heavy": ("الشاحنات والحافلات", "Trucks & buses"),

        "preset.cityIntersection": ("تصادم عند تقاطع في المدينة", "City intersection crash"),
        "preset.rushHourRearEnd": ("اصطدام خلفي وقت الذروة", "Rush-hour rear-end"),
        "preset.parkingBump": ("صدمة خفيفة عند موقف", "Low-speed parking bump"),
        "preset.driverSideTBone": ("صدمة جانبية من جهة السائق", "Driver-side T-bone"),
        "preset.laneChangeSideswipe": ("احتكاك عند تغيير المسار", "Lane-change sideswipe"),
        "preset.teenTree": ("سائق شاب وشجرة", "Teen driver hits tree"),
        "preset.nightHeadOn": ("تصادم أمامي ليلًا بلا حزام", "Night head-on, unbelted"),
        "preset.rainyCurve": ("خروج عن منعطف ممطر", "Off a rainy curve"),
        "preset.foggyPileup": ("تصادم متسلسل في الضباب", "Foggy highway pile-up"),
        "preset.icyCommute": ("طريق جليدي صباحًا", "Icy morning commute"),
        "preset.blackIceRollover": ("انقلاب على طريق متجمد", "Black-ice rollover"),
        "preset.unbeltedRollover": ("انقلاب ليلي بلا حزام", "Unbelted night rollover"),
        "preset.headOnHighway": ("تصادم أمامي على طريق ريفي", "Rural head-on"),
        "preset.ruralCrossroads": ("تصادم عند تقاطع ريفي", "Rural crossroads crash"),
        "preset.rampMerge": ("اندماج من منحدر طريق سريع", "Highway on-ramp merge"),
        "preset.barrierHighSpeed": ("اصطدام بحاجز بسرعة عالية", "High-speed barrier crash"),
        "preset.nightPedestrian": ("مُشاة ليلًا تحت المطر", "Pedestrian, rainy night"),
        "preset.childPedestrian": ("طفل يعبر الشارع", "Child crossing the street"),
        "preset.seniorPedestrian": ("مسنّة تعبر عند تقاطع", "Older pedestrian at a crossing"),
        "preset.highwayPedestrian": ("مُشاة على طريق سريع مظلم", "Pedestrian on a dark highway"),
        "preset.cyclistDusk": ("دراج هوائي عند الغسق", "Cyclist at dusk"),
        "preset.ruralCyclist": ("دراج هوائي على طريق ريفي", "Cyclist on a rural road"),
        "preset.noHelmetRider": ("دراج ناري بلا خوذة", "Rider without helmet"),
        "preset.helmetedRider": ("دراج ناري بخوذة على طريق سريع", "Helmeted rider on a highway"),
        "preset.childBackSeat": ("طفل في المقعد الخلفي", "Child in the back seat"),
        "preset.unrestrainedChild": ("طفل بلا مقعد أمان", "Child without a car seat"),
        "preset.teenPassenger": ("راكب مراهق بلا حزام", "Unbelted teen passenger"),
        "preset.seniorLeftTurn": ("سائقة مسنّة تنعطف يسارًا", "Older driver turning left"),
        "preset.pickupBedRider": ("راكب في صندوق بيك أب", "Riding in a pickup bed"),
        "preset.truckInterstate": ("شاحنة على طريق سريع", "Truck on the interstate"),
        "preset.carVsSemi": ("سيارة تصطدم بشاحنة عابرة", "Car into a crossing semi"),
        "preset.truckRollover": ("انقلاب شاحنة على منحدر", "Truck rollover on a ramp"),
        "preset.busPassenger": ("راكبة حافلة في المدينة", "City bus passenger"),
        "preset.schoolBus": ("حافلة مدرسية صُدمت من الخلف", "School bus, rear-ended"),
    ]
}

// MARK: - Risk of every listed scenario

extension PredictorModel {
    /// The 24 model inputs of a listed scenario, without applying it.
    static func inputs(for preset: Preset) -> [String: Any] {
        var payload: [String: Any] = resolvedValues(preset)
        payload["speed_limit"] = preset.speed
        payload["hour"] = preset.hour
        payload["vehicle_age"] = preset.vehicleAge
        return payload
    }
}

@MainActor
protocol ScenarioBatchServing: AnyObject {
    var isReady: Bool { get }
    func predictBatch(_ rows: [[String: Any]]) async throws -> [Prediction]
}

extension MLEngine: ScenarioBatchServing {}

/// The serious-or-fatal probability of every listed scenario, scored in one batch request when
/// the engine is ready, for the figure beside each row. Rows show no figure until it arrives.
@MainActor
final class ScenarioRiskModel: ObservableObject {
    @Published private(set) var severe: [String: Double] = [:]
    @Published private(set) var failed = false
    /// The model the current figures (or the request in flight) belong to.
    private var requestedKey: String?
    private var task: Task<Void, Never>?
    private static let log = Logger(subsystem: "AccidentIQ", category: "scenarios")

    struct MismatchError: LocalizedError {
        let expected: Int
        let received: Int
        var errorDescription: String? { "Expected \(expected) scenario results, received \(received)." }
    }

    func refresh(engine: any ScenarioBatchServing, modelKey: String) {
        guard engine.isReady, modelKey != requestedKey else { return }
        requestedKey = modelKey
        task?.cancel()
        let presets = PredictorModel.presets
        let rows = presets.map(PredictorModel.inputs(for:))
        task = Task { [weak self] in
            do {
                let results = try await engine.predictBatch(rows)
                guard results.count == presets.count else {
                    throw MismatchError(expected: presets.count, received: results.count)
                }
                guard !Task.isCancelled, let self, self.requestedKey == modelKey else { return }
                self.severe = Dictionary(uniqueKeysWithValues: zip(presets.map(\.id), results.map(\.severeProbability)))
                self.failed = false
            } catch {
                guard !Task.isCancelled, let self, self.requestedKey == modelKey else { return }
                // Figures are optional: the list stays usable, and the next ready engine retries.
                self.requestedKey = nil
                if !(error is CancellationError) {
                    self.failed = true
                    Self.log.error("Scenario risks unavailable: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }
}
