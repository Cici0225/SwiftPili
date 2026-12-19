import Foundation
import UIKit

struct NetworkSpeedSamplingFence: Equatable, Sendable {
    let streamGeneration: Int

    func accepts(currentStreamGeneration: Int) -> Bool {
        streamGeneration == currentStreamGeneration
    }
}

extension PlayerViewModel {

    // MARK: - Network speed sampling

    func startSpeedSampling() {
        speedSampleTask?.cancel()
        byteRateSampler.reset()
        pipelineGoodput = 0
        if stats.networkSpeed != 0 { stats.networkSpeed = 0 }

        let samplingStartedAt = CACurrentMediaTime()
        let initialReading = currentByteRateReading()
        byteRateSampler.seed(initialReading, at: samplingStartedAt)

        let fence = NetworkSpeedSamplingFence(streamGeneration: loadGeneration)
        speedSampleTask = Task { @MainActor [weak self] in
            var lastSlowTickAt = samplingStartedAt
            var lastHealthPipelineBytes = initialReading.pipelineBytes

            while !Task.isCancelled {
                let sleepDuration: Duration
                let isBackground: Bool
                if let player = self,
                   fence.accepts(currentStreamGeneration: player.loadGeneration) {
                    let active = UIApplication.shared.applicationState == .active
                    isBackground = !active
                    if !active {
                        if !player.isPlaying && !player.isBuffering && !player.isSeekInFlight {
                            await Self.waitUntilAppBecomesActive()
                            continue
                        }
                        sleepDuration = .seconds(5)
                    } else if !player.isPlaying && !player.isBuffering && !player.isSeekInFlight {
                        sleepDuration = .seconds(5)
                    } else if player.shouldUseFastSpeedSampling(
                        now: CACurrentMediaTime(),
                        startedAt: samplingStartedAt
                    ) {
                        sleepDuration = .milliseconds(250)
                    } else {
                        sleepDuration = .seconds(1)
                    }
                } else {
                    return
                }
                try? await Task.sleep(for: sleepDuration)
                guard let self, !Task.isCancelled,
                      fence.accepts(currentStreamGeneration: self.loadGeneration) else { return }

                let tickNow = CACurrentMediaTime()
                let reading = self.currentByteRateReading()
                let slowElapsed = tickNow - lastSlowTickAt
                let shouldRunSlowTick = slowElapsed >= 0.95

                let healthGoodput: Double?
                if shouldRunSlowTick {
                    if reading.pipelineBytes >= lastHealthPipelineBytes, slowElapsed > 0 {
                        healthGoodput = Double(reading.pipelineBytes - lastHealthPipelineBytes) / slowElapsed
                    } else {
                        healthGoodput = nil
                    }
                    lastSlowTickAt = tickNow
                    lastHealthPipelineBytes = reading.pipelineBytes
                } else {
                    healthGoodput = nil
                }

                if shouldRunSlowTick && !isBackground {
                    self.sampleMultiConnectionDisplay()
                }
                self.publishNetworkSpeedSample(
                    reading,
                    at: tickNow,
                    evaluateHealth: shouldRunSlowTick,
                    healthGoodputOverride: healthGoodput
                )
                if shouldRunSlowTick && !isBackground {
                    self.stressTick()
                }
            }
        }
    }

    static func waitUntilAppBecomesActive() async {
        guard UIApplication.shared.applicationState != .active else { return }
        for await _ in NotificationCenter.default.notifications(named: UIApplication.didBecomeActiveNotification) {
            break
        }
    }

    private func shouldUseFastSpeedSampling(now: TimeInterval, startedAt: TimeInterval) -> Bool {
        guard UIApplication.shared.applicationState == .active else { return false }
        if isBuffering { return true }
        guard isPlaying else { return false }
        if now - startedAt < 4.0 { return true }
        if lastStreamStartAt > 0, now - lastStreamStartAt < 4.0 { return true }
        guard PlayerPlaybackPreferences.loadingDisplayMode == .seekBarCapsule
                || UserDefaults.standard.bool(forKey: "show_network_speed") else {
            return false
        }
        return showControls || PlayerPlaybackPreferences.speedCapsulePersistence == .alwaysPinned
    }

    private func currentByteRateReading() -> PlaybackByteRateSampler.Reading {
        let info = backend.dynamicInfo
        return PlaybackByteRateSampler.Reading(
            networkBytes: info?.networkBytesReceived ?? 0,
            pipelineBytes: info?.bytesRead ?? 0
        )
    }

    func publishNetworkSpeedSample(
        _ reading: PlaybackByteRateSampler.Reading,
        at now: TimeInterval,
        evaluateHealth: Bool = true,
        healthGoodputOverride: Double? = nil
    ) {
        guard let rates = byteRateSampler.sample(reading, at: now) else { return }
        if rates.pipelineAdvanced { lastBytesAdvanceAt = now }
        pipelineGoodput = rates.goodput
        if let network = rates.network, stats.networkSpeed != network {
            stats.networkSpeed = network
        }
        if evaluateHealth {
            evaluateDeliveryHealth(goodput: healthGoodputOverride ?? rates.goodput)
        }
    }

    // MARK: - Smart CDN delivery health (phase 1)

    private func evaluateDeliveryHealth(goodput: Double) {
        guard let runway = backend.bufferedContentAhead, runway.isFinite else {
            unhealthySamples = 0
            return
        }
        defer { lastRunway = runway }
        guard mode.usesOnlineVODServices, isPlaying, !isBuffering, !streamRecoveryOwnsWork,
              pendingSeekTarget == nil,
              !currentPlaybackTerminalState.isTerminal,
              canAutoRevive, error == nil,
              duration > 0,
              UIApplication.shared.applicationState == .active else {
            unhealthySamples = 0
            return
        }
        guard bufferedTime < duration - 5 else {
            unhealthySamples = 0
            return
        }
        guard CACurrentMediaTime() - lastStreamStartAt > 10 else {
            unhealthySamples = 0
            return
        }
        let requiredBps = Double(streamNominalBitrate) / 8 * Double(max(playbackRate, 1))
        guard requiredBps > 0 else {
            unhealthySamples = 0
            return
        }
        guard case .unhealthy(let severe) = DeliveryHealthSample.verdict(
            goodput: goodput,
            requiredBps: requiredBps,
            runway: runway,
            lastRunway: lastRunway
        ) else {
            unhealthySamples = 0
            return
        }
        unhealthySamples += 1
        let confirmSamples = severe ? 3 : 5
        let videoRunwayText = backend.videoDeliveryRunway
            .map { String(format: "%.1f", max(0, $0)) + "s" } ?? "n/a"
        PlayerLog.log("[SmartCDN] delivery health: goodput=\(Int(goodput / 1024))KB/s need≈\(Int(requiredBps * 1.2 / 1024))KB/s runway=\(String(format: "%.1f", runway))s video=\(videoRunwayText)\(severe ? " SEVERE" : "") (\(unhealthySamples)/\(confirmSamples))")
        guard unhealthySamples >= confirmSamples else { return }
        unhealthySamples = 0
        guard currentAid != nil, currentCid != nil else { return }
        guard Self.cdnFallbackEnabled else {
            PlayerLog.log("[SmartCDN] delivery still unhealthy — automatic CDN fallback is disabled")
            return
        }
        guard budget.canSwitchCDN else {
            PlayerLog.log("[SmartCDN] delivery still unhealthy — no hosts left to try; recovery that isn't a host swap owns it from here")
            return
        }
        PlayerLog.log("[SmartCDN] 🔁 proactive switch: edge can't sustain the stream — switching CDN at t=\(String(format: "%.1f", mediaTime)) before the stall")
        scheduleCDNSwitch(reason: "sustained under-delivery")
    }
}
