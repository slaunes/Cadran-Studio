import CoreGraphics

// Preview values stay outside the project. The compiled dial reads both
// fields from the watch and never bakes the example into the background.
struct WeatherSample {
    var code = 1
    var temperature = 21

    static let conditions: [(code: Int, title: String)] = [
        (0, "Soleil"), (1, "Éclaircies"), (2, "Couvert"), (3, "Averses"),
        (4, "Orage"), (5, "Grêle"), (6, "Pluie et neige"), (7, "Pluie fine"),
        (8, "Pluie"), (10, "Forte pluie"), (14, "Neige"), (18, "Brouillard"),
        (19, "Pluie verglaçante"), (29, "Poussière"), (30, "Vent"),
        (53, "Brume"), (99, "Indisponible")
    ]

    static func symbol(_ code: Int) -> String {
        switch code {
        case 0: "sun.max.fill"
        case 1: "cloud.sun.fill"
        case 2, 301: "cloud.fill"
        case 3: "cloud.sun.rain.fill"
        case 4: "cloud.bolt.rain.fill"
        case 5: "cloud.hail.fill"
        case 6, 19: "cloud.sleet.fill"
        case 7: "cloud.drizzle.fill"
        case 8: "cloud.rain.fill"
        case 9, 10: "cloud.heavyrain.fill"
        case 13...17, 33: "cloud.snow.fill"
        case 18: "cloud.fog.fill"
        case 20, 29: "sun.dust.fill"
        case 30: "wind"
        case 53: "sun.haze.fill"
        default: "questionmark.circle"
        }
    }

    static func icons(size: Int, color: CGColor) -> [CGImage] {
        var images = [String: CGImage]()
        return WatchExport.weatherCodes.map { code in
            let name = symbol(code)
            if let cached = images[name] { return cached }
            let icon = Renderer.symbol(name, size: size, color: color)
            images[name] = icon
            return icon
        }
    }
}
