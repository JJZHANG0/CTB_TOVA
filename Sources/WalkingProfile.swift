import Foundation

/// A one-time local calculation. The answers are never serialized.
struct WalkingProfile {
    enum Age: String, CaseIterable {
        case unspecified = "不填写"
        case twenties = "21–30 岁", thirties = "31–40 岁", forties = "41–50 岁", fifties = "51–60 岁"
        case earlySixties = "61–65 岁", lateSixties = "66–70 岁"
        case earlySeventies = "71–75 岁", lateSeventies = "76–80 岁", oldest = "81–90 岁"
        case outsideSample = "其他年龄"

        // Mean single step (cm) and mean step/height ratio (%).
        // Lau et al., The Yishun Study, tables 3–4. doi:10.2147/CIA.S270407.
        // Population references, not individual measurements or a mobility assessment.
        fileprivate var reference: (male: Reference, female: Reference)? {
            switch self {
            case .unspecified: return ((57.60, 34), (55.39, 36))
            case .twenties: return ((62.95, 36), (59.67, 37))
            case .thirties: return ((60.96, 36), (59.53, 38))
            case .forties: return ((61.35, 37), (58.84, 37))
            case .fifties: return ((61.16, 36), (57.95, 37))
            case .earlySixties: return ((60.63, 36), (56.87, 37))
            case .lateSixties: return ((59.73, 36), (55.31, 36))
            case .earlySeventies: return ((54.15, 33), (52.54, 34))
            case .lateSeventies: return ((51.34, 32), (47.87, 32))
            case .oldest: return ((45.35, 28), (46.39, 31))
            case .outsideSample: return nil
            }
        }
    }

    fileprivate typealias Reference = (centimeters: Double, percent: Double)
    enum Gender: String, CaseIterable {
        case unspecified = "不填写", female = "女", male = "男"
    }

    var age = Age.unspecified
    var gender = Gender.unspecified
    var height: Int?

    var suggestion: Int? {
        guard let pair = age.reference, age != .unspecified || height != nil else { return nil }
        if let height, !(120...220).contains(height) { return nil }
        func length(_ reference: Reference) -> Double {
            guard let height else { return reference.centimeters }
            return Double(height) * reference.percent / 100
        }
        let cm: Double
        switch gender {
        case .male: cm = length(pair.male)
        case .female: cm = length(pair.female)
        case .unspecified: cm = (length(pair.male) + length(pair.female)) / 2
        }
        return Int(cm.rounded())
    }

    /// The distance of ten ordinary steps in meters, rounded to one centimeter per step.
    static func calibratedCentimeters(_ input: String) -> Int? {
        let cleaned = input.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "٫", with: ".")
        guard cleaned.allSatisfy({ $0.isNumber || $0 == "." }),
              let meters = Double(cleaned), (2.5...13).contains(meters) else { return nil }
        return Int((meters * 10).rounded())
    }
}

enum StepLength {
    static let key = "stepLengthMeters"
    static let completedKey = "didFinishWalkingSetup"
    static let standard = 65
    static let validRange = 25...130

    static func centimeters(_ meters: Double?) -> Int? {
        guard let meters, (0.25...1.30).contains(meters) else { return nil }
        return Int((meters * 100).rounded())
    }

    // Only call for a confirmed horizontal distance, never a camera depth sample.
    static func steps(horizontalMeters: Double, centimeters: Int) -> Int {
        // The AR sensor provides Float values. Resolve sub-millimeter noise before rounding half steps.
        let millimeters = (horizontalMeters * 1_000).rounded()
        return max(1, Int((millimeters / Double(centimeters * 10)).rounded()))
    }

    static func hasPriorSetup(_ defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: completedKey) || defaults.bool(forKey: "heardLocalWelcome")
            || centimeters(defaults.object(forKey: key) as? Double) != nil
            || defaults.data(forKey: "entries") != nil
    }
}
