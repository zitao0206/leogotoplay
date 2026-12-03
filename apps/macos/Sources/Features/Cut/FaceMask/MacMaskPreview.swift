import AppKit
import AVFoundation
import CoreImage
import LeogotoPlayCore
import SwiftUI
import Vision

struct MacMaskPreview: View {
    let url: URL

    @State var player = AVPlayer()
    @State var duration: Double = 0
    @State var time: Double = 0
    @State var isPlaying = false
    @State var isScrubbing = false
    @State var timeObserver: Any?

    var body: some View {
        VStack(spacing: 8) {
            MacPlayerSurface(player: player)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)

            HStack(spacing: 12) {
                Button {
                    togglePlay()
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(MacTheme.accent, in: Circle())
                }
                .buttonStyle(.plain)

                VStack(spacing: 2) {
                    Slider(
                        value: Binding(
                            get: { min(time, max(duration, 0.01)) },
                            set: { newValue in
                                time = newValue
                                seek(to: newValue)
                            }
                        ),
                        in: 0...max(duration, 0.01),
                        onEditingChanged: { editing in
                            isScrubbing = editing
                            if editing {
                                player.pause()
                                isPlaying = false
                            }
                        }
                    )
                    .tint(MacTheme.accent)

                    HStack {
                        Text(time.timecode)
                        Spacer()
                        Text(duration.timecode)
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.45))
                }
            }
        }
        .padding(10)
        .background(MacTheme.surface)
        .onAppear {
            player.replaceCurrentItem(with: AVPlayerItem(url: url))
            let asset = AVURLAsset(url: url)
            Task {
                let seconds = (try? await asset.load(.duration).seconds) ?? 0
                await MainActor.run { duration = seconds }
            }
            timeObserver = player.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
                queue: .main
            ) { current in
                guard !isScrubbing else { return }
                time = current.seconds
                if let item = player.currentItem, item.duration.seconds > 0,
                   current.seconds >= item.duration.seconds - 0.05 {
                    isPlaying = false
                }
            }
        }
        .onDisappear {
            if let timeObserver { player.removeTimeObserver(timeObserver) }
            player.pause()
        }
    }

    func togglePlay() {
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            if duration > 0, time >= duration - 0.1 {
                seek(to: 0)
                time = 0
            }
            player.play()
            isPlaying = true
        }
    }

    func seek(to seconds: Double) {
        let target = CMTime(seconds: seconds, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }
}
