import Foundation

// MARK: - Models for JSON Parsing
struct FanJSON: Codable, Identifiable {
    let id: Int
    let name: String
    let currentSpeed: Int
    let minSpeed: Int
    let maxSpeed: Int
    let targetSpeed: Int
    let mode: Int
}

struct SystemStatusJSON: Codable {
    let fans: [FanJSON]
    let cpuTemp: Double?
    let gpuTemp: Double?
    let batteryTemp: Double?
}

// MARK: - Auto-Trigger Rules Model
struct TriggerRule: Identifiable, Codable, Hashable {
    var id = UUID()
    var isEnabled: Bool = true
    var sensor: SensorType = .cpu
    var thresholdTemp: Double = 45.0
    var targetSpeedPercent: Double = 50.0
    var ruleType: RuleType = .threshold
    var minTemp: Double = 40.0
    var maxTemp: Double = 80.0
    var minSpeedPercent: Double = 20.0
    var maxSpeedPercent: Double = 100.0
    
    enum SensorType: String, Codable, CaseIterable, Hashable {
        case cpu = "CPU"
        case gpu = "GPU"
        case battery = "Battery"
    }

    enum RuleType: String, Codable, CaseIterable {
        case threshold = "Threshold"
        case curve = "Min/Max Curve"
    }

    init(
        id: UUID = UUID(),
        isEnabled: Bool = true,
        sensor: SensorType = .cpu,
        thresholdTemp: Double = 45.0,
        targetSpeedPercent: Double = 50.0,
        ruleType: RuleType = .threshold,
        minTemp: Double = 40.0,
        maxTemp: Double = 80.0,
        minSpeedPercent: Double = 20.0,
        maxSpeedPercent: Double = 100.0
    ) {
        self.id = id
        self.isEnabled = isEnabled
        self.sensor = sensor
        self.thresholdTemp = thresholdTemp
        self.targetSpeedPercent = targetSpeedPercent
        self.ruleType = ruleType
        self.minTemp = minTemp
        self.maxTemp = maxTemp
        self.minSpeedPercent = minSpeedPercent
        self.maxSpeedPercent = maxSpeedPercent
    }

    enum CodingKeys: String, CodingKey {
        case id, isEnabled, sensor, thresholdTemp, targetSpeedPercent, ruleType, minTemp, maxTemp, minSpeedPercent, maxSpeedPercent
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        // Unknown or differently cased enum values used to fail the whole saved list, and
        // `loadRules` then replaced every rule with the defaults. Match case-insensitively;
        // a value that still doesn't match keeps the rule but disables it, so a rule the app
        // can't understand never forces the fans.
        var isUnderstood = true
        let sensorName: String?
        do {
            sensorName = try container.decodeIfPresent(String.self, forKey: .sensor)
        } catch {
            // Present but not a string (e.g. a number or object): not understood.
            sensorName = nil
            isUnderstood = false
        }
        if let sensorName {
            if let match = SensorType.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(sensorName) == .orderedSame }) {
                sensor = match
            } else {
                sensor = .cpu
                isUnderstood = false
            }
        } else {
            sensor = .cpu
        }
        thresholdTemp = try container.decodeIfPresent(Double.self, forKey: .thresholdTemp) ?? 45.0
        targetSpeedPercent = try container.decodeIfPresent(Double.self, forKey: .targetSpeedPercent) ?? 50.0
        let ruleTypeName: String?
        do {
            ruleTypeName = try container.decodeIfPresent(String.self, forKey: .ruleType)
        } catch {
            // Present but not a string (e.g. a number or object): not understood.
            ruleTypeName = nil
            isUnderstood = false
        }
        if let ruleTypeName {
            if let match = RuleType.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(ruleTypeName) == .orderedSame }) {
                ruleType = match
            } else {
                ruleType = .threshold
                isUnderstood = false
            }
        } else {
            ruleType = .threshold
        }
        minTemp = try container.decodeIfPresent(Double.self, forKey: .minTemp) ?? 40.0
        maxTemp = try container.decodeIfPresent(Double.self, forKey: .maxTemp) ?? 80.0
        minSpeedPercent = try container.decodeIfPresent(Double.self, forKey: .minSpeedPercent) ?? 20.0
        maxSpeedPercent = try container.decodeIfPresent(Double.self, forKey: .maxSpeedPercent) ?? 100.0
        if !isUnderstood {
            isEnabled = false
        }
    }
}
