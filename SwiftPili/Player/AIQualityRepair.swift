import Foundation

extension PlayerViewModel {
    /// Bilibili's server-side AI repair tier (`qn=100`).
    /// Requires an eligible account (大会员) and a video B站 has already repaired;
    /// when unavailable the playurl response simply will not advertise it.
    static let aiRepairQuality = 100
}
