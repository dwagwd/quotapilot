import Foundation

// One account timeline for every consumer of the per-model budget (QP-A-1, QP-A-2, QP-A-17; docs/REVIEW-2026-12-14-astra-0.10.0.md).
// Quota samples carry the account that was read; token buckets of older versions carry none. Every budget consumer (calibration, the split
// of the current window, the outlook, `newestTokenAt`, the standalone `budget` command and `doctor`) takes its token buckets through
// `owns(_:account:)` and picks its account through `latestAccount`, so no figure can cross accounts whatever window each account reported.
// Pure functions over the recorded history: the same decision on every platform and in every test.

public struct CodexAccountTimeline {
    /// One recorded Codex quota reading of any window. `account` is nil for a reading that named none (then nothing around it is anyone's).
    struct Sample: Equatable { let t: Double; let account: String? }

    /// Codex quota samples of every window, oldest first. Estimates (Claude desktop anchors) and other agents are not part of it.
    let samples: [Sample]

    public init(quota: [HistoryRecord]) {
        samples = quota.filter { $0.isQuota && $0.agent == "codex" && !$0.isEstimate && $0.t.isFinite }
            .map { Sample(t: $0.t, account: Self.clean($0.acct)) }
            .sorted { ($0.t, $0.account ?? "") < ($1.t, $1.account ?? "") }
    }

    /// A blank identity is no identity (QP-A-3): it must never become an account of its own.
    static func clean(_ raw: String?) -> String? {
        guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    /// The account of the newest reading, when every reading at that time names the same account. nil: no reading, or the newest one named
    /// no account or two accounts at once (ambiguous: nothing is shown). `since` is when that account's unbroken run of readings began.
    public var latestAccount: (account: String, since: Double)? {
        guard let newest = samples.last?.t else { return nil }
        let atNewest = samples.filter { $0.t == newest }
        guard let account = atNewest.first?.account, atNewest.allSatisfy({ $0.account == account }) else { return nil }
        var since = newest
        for sample in samples.reversed() { if sample.account == account { since = sample.t } else { break } }
        return (account, since)
    }

    /// The account that owns a token bucket recorded at `start` (it covers `start..<start + bucketSeconds`), or nil when that cannot be
    /// said: the last reading at or before the bucket, every reading inside it and the first reading at or after its end must all name the
    /// same account. Readings of any window count. A bucket before the first reading, after the last one, or across a change is ambiguous.
    func legacyOwner(bucketStart start: Double, bucketSeconds: Double = UsageHistoryRecorder.tokenBucket) -> String? {
        let end = start + bucketSeconds
        // First index with t > start: the readings just before the bucket are the ones before it (all of them at that one time).
        var low = 0, high = samples.count
        while low < high { let mid = (low + high) / 2; if samples[mid].t > start { high = mid } else { low = mid + 1 } }
        guard low > 0, let account = samples[low - 1].account else { return nil }
        // Readings of several windows can share a timestamp: every one of them must agree, at the start and at the confirming end.
        var before = low - 1
        while before > 0, samples[before - 1].t == samples[low - 1].t { before -= 1 }
        guard samples[before..<low].allSatisfy({ $0.account == account }) else { return nil }
        var index = low
        var confirmedAt: Double?
        while index < samples.count {
            let sample = samples[index]
            if let confirmedAt, sample.t > confirmedAt { return account }   // the whole confirming timestamp agreed
            guard sample.account == account else { return nil }
            if confirmedAt == nil, sample.t >= end { confirmedAt = sample.t }
            index += 1
        }
        return confirmedAt == nil ? nil : account   // nothing at or after the end of the bucket confirms the account
    }

    /// Whether any reading from `start` through `end` names an account other than `account` (or none).
    func contradicts(_ account: String, from start: Double, to end: Double) -> Bool {
        var low = 0, high = samples.count
        while low < high { let mid = (low + high) / 2; if samples[mid].t >= start { high = mid } else { low = mid + 1 } }
        var index = low
        while index < samples.count, samples[index].t <= end { if samples[index].account != account { return true }; index += 1 }
        return false
    }

    /// Whether a Codex token bucket belongs to `account`. A bucket that carries its account (recorded since 0.10.0 under a confirmed identity)
    /// belongs to it; an older one belongs to the account the readings around it name, if they agree. A nil account owns nothing.
    public func owns(_ bucket: HistoryRecord, account: String?) -> Bool {
        guard bucket.isTokens, bucket.agent == "codex", let account = Self.clean(account) else { return false }
        // A stamp is the account that was confirmed after the event; a reading inside the bucket naming anyone else contradicts it.
        if let stamped = Self.clean(bucket.acct) {
            return stamped == account && !contradicts(stamped, from: bucket.t, to: bucket.t + UsageHistoryRecorder.tokenBucket)
        }
        return legacyOwner(bucketStart: bucket.t) == account
    }

    /// The Codex token buckets of one account.
    public func buckets(_ tokens: [HistoryRecord], account: String?) -> [HistoryRecord] {
        tokens.filter { owns($0, account: account) }
    }
}
