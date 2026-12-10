import SwiftUI

extension WatchExport.Field {
    var title: String { details.title }
    var symbolName: String { details.symbol }
    var example: Int { details.value }

    private var details: (title: String, symbol: String, value: Int) {
        switch self {
        case .image: ("Image", "photo", 0)
        case .hour: ("Heures", "clock", 10)
        case .minute: ("Minutes", "clock.arrow.circlepath", 9)
        case .second: ("Secondes", "timer", 34)
        case .day: ("Jour du mois", "calendar", 9)
        case .month: ("Mois", "calendar", 12)
        case .year: ("Année", "calendar", 2026)
        case .weekday: ("Jour de la semaine", "calendar", 3)
        case .steps: ("Pas", "figure.walk", 8426)
        case .heart: ("Fréquence cardiaque", "heart.fill", 78)
        case .battery: ("Batterie", "battery.75percent", 86)
        case .hourHand: ("Aiguille des heures", "clock.fill", 10)
        case .minuteHand: ("Aiguille des minutes", "clock.fill", 9)
        case .secondHand: ("Trotteuse", "timer", 34)
        case .batteryHand: Field.battery.details
        case .stepGoalHand: Field.stepPercent.details
        case .calorieGoalHand: Field.caloriePercent.details
        case .smallSeconds: ("Petite seconde", "timer", 34)
        case .smallMinutes: ("Compteur des minutes", "clock", 9)
        case .smallHours: ("Compteur 24 h", "clock", 10)
        case .calories: ("Calories", "flame.fill", 427)
        case .distance: ("Distance", "map", 6)
        case .temperature: ("Température", "thermometer.medium", 21)
        case .spo2: ("Oxygène sanguin", "drop.fill", 98)
        case .stress: ("Stress", "waveform.path.ecg", 31)
        case .sleep: ("Score de sommeil", "bed.double.fill", 87)
        case .alarmHour: ("Heures du réveil", "alarm", 7)
        case .alarmMinute: ("Minutes du réveil", "alarm", 30)
        case .charging: ("Charge", "bolt.fill", 1)
        case .bluetooth: ("Bluetooth", "antenna.radiowaves.left.and.right", 1)
        case .hourHigh: ("Dizaines des heures", "clock", 1)
        case .hourLow: ("Unités des heures", "clock", 0)
        case .minuteLow: ("Unités des minutes", "clock", 9)
        case .minuteHigh: ("Dizaines des minutes", "clock", 0)
        case .secondLow: ("Unités des secondes", "timer", 4)
        case .dayLow: ("Unités du jour", "calendar", 9)
        case .monthLow: ("Unités du mois", "calendar", 2)
        case .monthHigh: ("Dizaines du mois", "calendar", 1)
        case .heartZone: ("Zone de fréquence cardiaque", "heart.circle", 2)
        case .lunarMonth: ("Mois lunaire", "moon.stars", 11)
        case .lunarDay: ("Jour lunaire", "moon.stars", 1)
        case .feelsLike: ("Température ressentie", "thermometer.medium", 19)
        case .windLevel: ("Force du vent", "wind", 3)
        case .aqiLevel: ("Niveau de pollution", "aqi.medium", 2)
        case .uv: ("Indice UV", "sun.max", 4)
        case .dressIndex: ("Indice vestimentaire", "tshirt", 3)
        case .todayMax: ("Maximum aujourd’hui", "thermometer.sun", 24)
        case .todayMin: ("Minimum aujourd’hui", "thermometer.snowflake", 12)
        case .tomorrowMax: ("Maximum demain", "thermometer.sun", 25)
        case .tomorrowMin: ("Minimum demain", "thermometer.snowflake", 15)
        case .stand: ("Heures debout", "figure.stand", 8)
        case .sleepQuality: ("Qualité du sommeil", "moon.zzz.fill", 4)
        case .weatherIcon: ("Icône météo", "cloud.sun.fill", 1)
        case .weatherCode: ("Code météo", "cloud.sun", 1)
        case .humidity: ("Humidité (%)", "humidity", 68)
        case .windAngle: ("Direction du vent (°)", "location.north", 245)
        case .windSpeed: ("Vitesse du vent", "wind", 18)
        case .aqi: ("Indice de qualité de l’air", "aqi.medium", 42)
        case .rainChance: ("Probabilité de pluie (%)", "cloud.rain", 30)
        case .stepPercent: ("Objectif de pas (%)", "figure.walk", 84)
        case .heartMin: ("Fréquence minimale", "heart.fill", 55)
        case .heartMax: ("Fréquence maximale", "heart.fill", 142)
        case .caloriePercent: ("Objectif de calories (%)", "flame.fill", 71)
        case .standPercent: ("Objectif debout (%)", "figure.stand", 67)
        case .sleepPercent: ("Objectif de sommeil (%)", "bed.double", 94)
        case .lunarYear: ("Année lunaire", "moon.stars", 2026)
        case .pressure: ("Pression atmosphérique", "barometer", 1013)
        case .visibility: ("Visibilité", "eye", 12)
        case .sleepDuration: ("Durée de sommeil", "bed.double.fill", 451)
        case .amPm: ("Matin ou après-midi", "sunrise", 0)
        case .sleepStatus: ("Mode Sommeil", "moon.fill", 1)
        case .locked: ("Verrouillage", "lock.fill", 1)
        }
    }

    static var extras: [Self] { library.flatMap(\.fields) }
}

extension Kind {
    var field: WatchExport.Field {
        switch self {
        case .hour: .hour
        case .minute: .minute
        case .second: .second
        case .day: .day
        case .month: .month
        case .weekday: .weekday
        case .year: .year
        case .steps: .steps
        case .battery: .battery
        case .calories: .calories
        case .distance: .distance
        case .weather, .weatherIcon: .weatherIcon
        case .temperature: .temperature
        case .spo2: .spo2
        case .stress: .stress
        case .sleep: .sleep
        case .charging: .charging
        case .bluetooth: .bluetooth
        default: .heart
        }
    }
}

private struct Family {
    let title: String
    let icon: String
    let kinds: [Kind]
    let fields: [WatchExport.Field]
}

private let library = [
    Family(title: "Horloge et réveil", icon: "alarm", kinds: [.second, .alarm],
           fields: [.amPm, .alarmHour, .alarmMinute]),
    Family(title: "Calendrier", icon: "calendar", kinds: [.weekday, .day, .month, .year],
           fields: [.lunarDay, .lunarMonth, .lunarYear]),
    Family(title: "Activité", icon: "figure.walk", kinds: [.steps, .distance, .calories],
           fields: [.stand, .stepPercent, .caloriePercent, .standPercent]),
    Family(title: "Santé", icon: "heart", kinds: [.spo2, .stress],
           fields: [.heartMin, .heartMax, .heartZone]),
    Family(title: "Sommeil", icon: "bed.double", kinds: [.sleep],
           fields: [.sleepDuration, .sleepQuality, .sleepPercent, .sleepStatus]),
    Family(title: "Autres données météo", icon: "cloud.sun", kinds: [],
           fields: [.feelsLike, .todayMin, .todayMax, .tomorrowMin, .tomorrowMax,
                    .rainChance, .humidity, .uv, .dressIndex, .weatherCode]),
    Family(title: "Vent et qualité de l’air", icon: "wind", kinds: [],
           fields: [.windSpeed, .windAngle, .windLevel, .aqi, .aqiLevel, .pressure, .visibility]),
    Family(title: "État de la montre", icon: "applewatch", kinds: [.charging, .bluetooth], fields: [.locked]),
    Family(title: "Chiffres isolés", icon: "number", kinds: [],
           fields: [.hourHigh, .hourLow, .minuteHigh, .minuteLow, .secondLow, .dayLow, .monthHigh, .monthLow])
]

struct AddElementMenu: View {
    var studio: Studio

    var body: some View {
        Group {
            buttons([.hands, .gauge, .hour, .minute, .date, .heart, .battery, .text])
            Divider()
            buttons([.weather, .temperature, .weatherIcon])
            Divider()
            ForEach(library, id: \.title) { family in
                Menu {
                    buttons(family.kinds)
                    ForEach(family.fields, id: \.self) { field in
                        Button { studio.addSource(field) } label: {
                            Label(field.title, systemImage: field.symbolName)
                        }
                    }
                } label: {
                    Label(family.title, systemImage: family.icon)
                }
            }
        }
    }

    private func buttons(_ kinds: [Kind]) -> some View {
        ForEach(kinds, id: \.self) { kind in
            Button { studio.add(kind) } label: {
                Label(kind == .temperature ? "Température (°C)" : kind.rawValue, systemImage: kind.icon)
            }
        }
    }
}
