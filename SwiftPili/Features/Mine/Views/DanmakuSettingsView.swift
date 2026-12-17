import Foundation

enum DanmakuAreaPreset: CaseIterable, Identifiable, Sendable {
    case quarter
    case half
    case threeQuarters
    case full

    var id: Self { self }

    var fraction: Double {
        switch self {
        case .quarter: 0.25
        case .half: 0.50
        case .threeQuarters: 0.75
        case .full: 1.00
        }
    }

    static func matching(_ rawArea: Double) -> Self? {
        let effective = DanmakuRenderPreferences.effectiveDisplayArea(rawArea)
        return allCases.first { abs($0.fraction - effective) < 0.03 }
    }
}

enum DanmakuSpeedPreset: CaseIterable, Identifiable, Sendable {
    case verySlow
    case slow
    case standard
    case fast
    case veryFast

    var id: Self { self }

    var scrollLifetime: Double {
        switch self {
        case .verySlow: 15.0
        case .slow: 12.0
        case .standard: DanmakuRenderPreferences.defaultScrollLifetime
        case .fast: 6.5
        case .veryFast: 4.0
        }
    }

    static func nearest(for lifetime: Double) -> Self {
        let clamped = min(
            DanmakuRenderPreferences.scrollLifetimeRange.upperBound,
            max(DanmakuRenderPreferences.scrollLifetimeRange.lowerBound, lifetime)
        )
        return allCases.min {
            abs($0.scrollLifetime - clamped) < abs($1.scrollLifetime - clamped)
        } ?? .standard
    }
}

enum CloudDanmakuFilterValidationError: Error, Equatable, Sendable {
    case empty
    case invalidRegex(String)
    case duplicate
}

enum CloudDanmakuFilterValidation: Sendable {
    static func validate(
        pattern: String,
        kind: CloudDanmakuFilterRule.RuleKind,
        existingRules: [CloudDanmakuFilterRule]
    ) -> Result<String, CloudDanmakuFilterValidationError> {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.empty) }
        if kind == .regex {
            do {
                _ = try NSRegularExpression(pattern: trimmed)
            } catch {
                return .failure(.invalidRegex(error.localizedDescription))
            }
        }
        let isDuplicate = existingRules.contains { existing in
            guard existing.type == kind.rawValue else { return false }
            let existingTrimmed = existing.filter.trimmingCharacters(in: .whitespacesAndNewlines)
            if kind == .regex {
                return existingTrimmed == trimmed
            }
            return existingTrimmed.caseInsensitiveCompare(trimmed) == .orderedSame
        }
        if isDuplicate {
            return .failure(.duplicate)
        }
        return .success(trimmed)
    }
}
