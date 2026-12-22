import Foundation

/// Human-readable, localized names for the CRSS model inputs.
/// Codes are the readable categories produced by road_accident_ml_starter/features.py from the
/// NHTSA CRSS accident, vehicle and person tables (see that file for the raw-code mapping).
enum FeatureLabels {
    static let order = [
        "region", "urbanicity", "hour", "day_of_week", "light", "weather", "surface", "speed_limit",
        "alignment", "junction", "trafficway",
        "road_user", "counterpart", "collision_type", "impact_point", "rollover", "vehicles_involved", "vehicle_age",
        "person_role", "age_group", "sex", "protection", "airbag", "ejection",
    ]

    static func title(_ feature: String) -> String { tr("feature." + feature) }

    static func icon(_ feature: String) -> String {
        switch feature {
        case "region": return "map.fill"
        case "urbanicity": return "building.2.fill"
        case "day_of_week": return "calendar"
        case "light": return "sun.max.fill"
        case "weather": return "cloud.rain.fill"
        case "surface": return "drop.fill"
        case "alignment": return "arrow.turn.up.right"
        case "junction": return "arrow.triangle.branch"
        case "trafficway": return "road.lanes"
        case "road_user": return "car.fill"
        case "counterpart": return "car.2.fill"
        case "collision_type": return "car.side.rear.and.collision.and.car.side.front"
        case "impact_point": return "scope"
        case "rollover": return "arrow.triangle.2.circlepath"
        case "vehicles_involved": return "number"
        case "vehicle_age": return "calendar.badge.clock"
        case "person_role": return "person.fill"
        case "age_group": return "person.2.fill"
        case "sex": return "figure.stand"
        case "protection": return "shield.lefthalf.filled"
        case "airbag": return "balloon.fill"
        case "ejection": return "figure.fall"
        case "speed_limit": return "speedometer"
        default: return "clock.fill"
        }
    }

    static func option(_ feature: String, code: String) -> String {
        if code == "unknown" { return tr("opt.unknown") }
        let key = "opt.\(feature).\(code)"
        let t = tr(key)
        return t == key ? code : t
    }

    /// Factor keys in us_stats.json offered on the Insights screen.
    static let statsKeys = ["road_user", "collision_type", "protection", "airbag", "ejection", "light", "weather",
                            "surface", "junction", "urbanicity", "region", "age_group", "speed_limit", "hour",
                            "day_of_week"]

    /// Factors whose values have a natural order, listed in that order rather than ranked.
    static func ordinalRank(_ dim: String, code: String) -> Double? {
        switch dim {
        case "hour", "speed_limit", "day_of_week": return Double(code)
        case "age_group": return ageGroups.firstIndex(of: code).map(Double.init)
        default: return nil
        }
    }

    static let ageGroups = ["0_14", "15_24", "25_44", "45_64", "65_74", "75_plus"]

    static func statLabel(_ dim: String, code: String) -> String {
        switch dim {
        case "speed_limit": return "\(code) mph"
        case "hour": return String(format: "%02d:00", Int(code) ?? 0)
        default: return option(dim, code: code)
        }
    }
}

extension Strings {
    static let features: [String: (String, String)] = [
        "feature.region": ("المنطقة الأمريكية", "US region"),
        "feature.urbanicity": ("حضري / ريفي", "Urban / rural"),
        "feature.hour": ("الساعة", "Hour of day"),
        "feature.day_of_week": ("يوم الأسبوع", "Day of week"),
        "feature.light": ("الإضاءة", "Light"),
        "feature.weather": ("الطقس", "Weather"),
        "feature.surface": ("سطح الطريق", "Road surface"),
        "feature.speed_limit": ("حد السرعة", "Speed limit"),
        "feature.alignment": ("انحناء الطريق", "Road alignment"),
        "feature.junction": ("التقاطع", "Junction"),
        "feature.trafficway": ("نوع الطريق", "Trafficway"),
        "feature.road_user": ("مستخدم الطريق", "Road user"),
        "feature.counterpart": ("الطرف الآخر", "Other party"),
        "feature.collision_type": ("نوع التصادم", "Manner of collision"),
        "feature.impact_point": ("نقطة الاصطدام الأولى", "Initial impact point"),
        "feature.rollover": ("الانقلاب", "Rollover"),
        "feature.vehicles_involved": ("عدد المركبات", "Vehicles involved"),
        "feature.vehicle_age": ("عمر المركبة", "Vehicle age"),
        "feature.person_role": ("موقع الشخص", "Seat / role"),
        "feature.age_group": ("الفئة العمرية", "Age group"),
        "feature.sex": ("الجنس", "Sex"),
        "feature.protection": ("الحزام أو الخوذة", "Restraint / helmet"),
        "feature.airbag": ("الوسادة الهوائية", "Airbag"),
        "feature.ejection": ("القذف من المركبة", "Ejection"),

        "opt.unknown": ("غير معروف", "Unknown"),

        "opt.region.northeast": ("الشمال الشرقي", "Northeast"),
        "opt.region.midwest": ("الغرب الأوسط", "Midwest"),
        "opt.region.south": ("الجنوب", "South"),
        "opt.region.west": ("الغرب", "West"),

        "opt.urbanicity.urban": ("منطقة حضرية", "Urban area"),
        "opt.urbanicity.rural": ("منطقة ريفية", "Rural area"),

        "opt.day_of_week.1": ("الأحد", "Sunday"),
        "opt.day_of_week.2": ("الاثنين", "Monday"),
        "opt.day_of_week.3": ("الثلاثاء", "Tuesday"),
        "opt.day_of_week.4": ("الأربعاء", "Wednesday"),
        "opt.day_of_week.5": ("الخميس", "Thursday"),
        "opt.day_of_week.6": ("الجمعة", "Friday"),
        "opt.day_of_week.7": ("السبت", "Saturday"),

        "opt.light.daylight": ("ضوء النهار", "Daylight"),
        "opt.light.dawn_dusk": ("فجر أو غسق", "Dawn or dusk"),
        "opt.light.dark_lit": ("ظلام مع إنارة", "Dark – lighted"),
        "opt.light.dark_unlit": ("ظلام بلا إنارة", "Dark – not lighted"),

        "opt.weather.clear": ("صافٍ", "Clear"),
        "opt.weather.cloudy": ("غائم", "Cloudy"),
        "opt.weather.rain": ("مطر", "Rain"),
        "opt.weather.snow_sleet": ("ثلج أو برَد", "Snow or sleet"),
        "opt.weather.fog": ("ضباب أو دخان", "Fog, smog or smoke"),
        "opt.weather.other": ("رياح أو غبار", "Wind or dust"),

        "opt.surface.dry": ("جاف", "Dry"),
        "opt.surface.wet": ("مبلل", "Wet"),
        "opt.surface.snow_ice": ("ثلج أو جليد", "Snow or ice"),
        "opt.surface.other": ("رمل أو زيت أو طين", "Sand, oil or mud"),

        "opt.alignment.straight": ("مستقيم", "Straight"),
        "opt.alignment.curve": ("منعطف", "Curve"),

        "opt.junction.non_junction": ("ليس عند تقاطع", "Not at a junction"),
        "opt.junction.intersection": ("تقاطع", "Intersection"),
        "opt.junction.driveway": ("مدخل خاص", "Driveway access"),
        "opt.junction.interchange": ("منحدر أو تقاطع سريع", "Interchange or ramp"),
        "opt.junction.other": ("موقع آخر", "Other location"),

        "opt.trafficway.undivided": ("باتجاهين بلا فاصل", "Two-way, not divided"),
        "opt.trafficway.divided": ("باتجاهين مع فاصل", "Two-way, divided"),
        "opt.trafficway.one_way": ("باتجاه واحد", "One-way"),
        "opt.trafficway.ramp": ("منحدر دخول أو خروج", "Entrance or exit ramp"),

        "opt.road_user.car": ("سيارة ركاب", "Passenger car"),
        "opt.road_user.suv": ("سيارة SUV", "SUV"),
        "opt.road_user.van": ("فان", "Van or minivan"),
        "opt.road_user.pickup": ("بيك أب أو شاحنة خفيفة", "Pickup or light truck"),
        "opt.road_user.large_truck": ("شاحنة كبيرة", "Large truck"),
        "opt.road_user.bus": ("حافلة", "Bus"),
        "opt.road_user.motorcycle": ("دراجة نارية", "Motorcycle"),
        "opt.road_user.pedestrian": ("مُشاة", "Pedestrian"),
        "opt.road_user.cyclist": ("دراج هوائي", "Bicyclist"),
        "opt.road_user.other": ("أخرى", "Other"),

        "opt.counterpart.none": ("لا مركبة أخرى", "No other vehicle"),
        "opt.counterpart.car": ("سيارة ركاب", "Passenger car"),
        "opt.counterpart.light_truck": ("SUV أو فان أو بيك أب", "SUV, van or pickup"),
        "opt.counterpart.heavy": ("شاحنة كبيرة أو حافلة", "Large truck or bus"),
        "opt.counterpart.motorcycle": ("دراجة نارية", "Motorcycle"),
        "opt.counterpart.other": ("أخرى", "Other"),

        "opt.collision_type.rear_end": ("اصطدام من الخلف", "Rear-end"),
        "opt.collision_type.head_on": ("تصادم وجهًا لوجه", "Head-on"),
        "opt.collision_type.angle": ("اصطدام بزاوية", "Angle"),
        "opt.collision_type.sideswipe": ("احتكاك جانبي", "Sideswipe"),
        "opt.collision_type.other_vehicle": ("تصادم آخر", "Other collision"),
        "opt.collision_type.fixed_object": ("جسم ثابت", "Fixed object"),
        "opt.collision_type.rollover": ("انقلاب", "Rollover"),
        "opt.collision_type.pedestrian_cyclist": ("صدم مُشاة أو دراج", "Pedestrian or cyclist"),
        "opt.collision_type.parked_vehicle": ("مركبة متوقفة", "Parked vehicle"),
        "opt.collision_type.other": ("حدث بلا تصادم", "Non-collision event"),

        "opt.impact_point.front": ("الأمام", "Front"),
        "opt.impact_point.left": ("الجانب الأيسر", "Left side"),
        "opt.impact_point.right": ("الجانب الأيمن", "Right side"),
        "opt.impact_point.rear": ("الخلف", "Rear"),
        "opt.impact_point.top_under": ("السقف أو الأسفل", "Top or undercarriage"),
        "opt.impact_point.non_collision": ("بلا اصطدام", "Non-collision"),

        "opt.rollover.no": ("لا انقلاب", "No rollover"),
        "opt.rollover.yes": ("انقلبت المركبة", "Rollover"),

        "opt.vehicles_involved.1": ("مركبة واحدة", "One vehicle"),
        "opt.vehicles_involved.2": ("مركبتان", "Two vehicles"),
        "opt.vehicles_involved.3_plus": ("ثلاث مركبات أو أكثر", "Three or more"),

        "opt.person_role.driver": ("السائق", "Driver"),
        "opt.person_role.front_passenger": ("راكب أمامي", "Front passenger"),
        "opt.person_role.rear_passenger": ("راكب خلفي", "Rear passenger"),
        "opt.person_role.other_occupant": ("راكب آخر", "Other occupant"),
        "opt.person_role.non_motorist": ("خارج المركبة", "Non-motorist"),

        "opt.age_group.0_14": ("⁦0–14⁩ سنة", "0–14 years"),
        "opt.age_group.15_24": ("⁦15–24⁩ سنة", "15–24 years"),
        "opt.age_group.25_44": ("⁦25–44⁩ سنة", "25–44 years"),
        "opt.age_group.45_64": ("⁦45–64⁩ سنة", "45–64 years"),
        "opt.age_group.65_74": ("⁦65–74⁩ سنة", "65–74 years"),
        "opt.age_group.75_plus": ("75 سنة فأكثر", "75 and over"),

        "opt.sex.male": ("ذكر", "Male"),
        "opt.sex.female": ("أنثى", "Female"),

        "opt.protection.belt": ("حزام الأمان مربوط", "Seat belt used"),
        "opt.protection.child_seat": ("مقعد أطفال", "Child restraint"),
        "opt.protection.none": ("بلا حزام", "No restraint"),
        "opt.protection.helmet": ("خوذة", "Helmet"),
        "opt.protection.no_helmet": ("بلا خوذة", "No helmet"),
        "opt.protection.not_applicable": ("لا ينطبق", "Not applicable"),

        "opt.airbag.deployed": ("انتفخت", "Deployed"),
        "opt.airbag.not_deployed": ("لم تنتفخ", "Not deployed"),
        "opt.airbag.not_applicable": ("لا ينطبق", "Not applicable"),

        "opt.ejection.not_ejected": ("لم يُقذف", "Not ejected"),
        "opt.ejection.ejected": ("قُذف خارجها", "Ejected"),
        "opt.ejection.not_applicable": ("لا ينطبق", "Not applicable"),
    ]
}
