#if os(macOS)
import SwiftUI
import AppKit
import AVKit

/// Her ask (Dec 23): play a take inside the app. Plain playback of the file the rough cut uses
/// (the kept copy for a good take), picture and sound, from the countdown's zero (the file
/// itself starts there). Its own window, not a sheet, so the remote's keys still run the
/// camera while it's open; the player never takes Now Playing, so the media keys do too.
struct TakePreviewView: View {
    @ObservedObject var model: ReceiverModel

    var body: some View {
        Group {
            if let take = model.takes.first(where: { $0.id == model.previewTake }),
               let path = take.info.good ? (take.goodPath ?? take.finalPath) : take.finalPath {
                VStack(spacing: 0) {
                    PlayerView(url: URL(fileURLWithPath: path))
                        .id(path)
                    HStack {
                        Text(take.info.displayName).font(.headline)
                        Spacer()
                    }
                    .padding(8)
                }
            } else {
                Text("Pick a take and choose Preview.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 480, minHeight: 300)
    }
}

private struct PlayerView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.updatesNowPlayingInfoCenter = false
        view.player = AVPlayer(url: url)
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {}

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player?.pause()
        view.player = nil
    }
}
#endif
