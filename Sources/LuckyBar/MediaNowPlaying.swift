import Combine
import Darwin
import SwiftUI

typealias GetNowPlayingInfoFn = @convention(c) (DispatchQueue, @escaping ([String: Any]) -> Void) -> Void
typealias SendMediaCommandFn = @convention(c) (Int, Any?) -> Bool

final class MediaNowPlaying: ObservableObject {
    enum MediaAction { case togglePlayPause, nextTrack, previousTrack }

    private static let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY)
    static var frameworkLoaded: Bool { handle != nil }
    static let getNowPlayingInfoFn: GetNowPlayingInfoFn? = symbol("MRMediaRemoteGetNowPlayingInfo")
    static let sendCommandFn: SendMediaCommandFn? = symbol("MRMediaRemoteSendCommand")

    @Published private(set) var track: String?
    @Published private(set) var isPlaying: Bool?
    private var timer: Timer?

    func start() {
        guard timer == nil, Self.getNowPlayingInfoFn != nil else { return }
        refresh()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func togglePlayPause() { perform(.togglePlayPause) }
    func nextTrack() { perform(.nextTrack) }
    func previousTrack() { perform(.previousTrack) }

    static func command(for action: MediaAction) -> Int {
        switch action {
        case .togglePlayPause: return 2
        case .nextTrack: return 4
        case .previousTrack: return 5
        }
    }

    static func trackText(_ info: [String: Any]) -> String? {
        guard let title = info["kMRMediaRemoteNowPlayingInfoTitle"] as? String, !title.isEmpty else { return nil }
        if let artist = info["kMRMediaRemoteNowPlayingInfoArtist"] as? String, !artist.isEmpty {
            return "\(title) — \(artist)"
        }
        return title
    }

    static func playingState(_ info: [String: Any]) -> Bool? {
        guard let rate = info["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? NSNumber else { return nil }
        return rate.doubleValue > 0
    }

    private static func symbol<T>(_ name: String) -> T? {
        guard let handle, let pointer = dlsym(handle, name) else { return nil }
        return unsafeBitCast(pointer, to: T.self)
    }

    private func perform(_ action: MediaAction) {
        _ = Self.sendCommandFn?(Self.command(for: action), nil)
        refresh()
    }

    private func refresh() {
        guard let getNowPlayingInfo = Self.getNowPlayingInfoFn else {
            track = nil
            isPlaying = nil
            return
        }
        getNowPlayingInfo(DispatchQueue.main) { [weak self] info in
            self?.track = Self.trackText(info)
            self?.isPlaying = Self.playingState(info)
        }
    }
}

struct NowPlayingRow: View {
    @ObservedObject var media: MediaNowPlaying

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "music.note").frame(width: 20)
            Text(media.track ?? tr("Nothing Playing", "没有正在播放"))
                .fontWeight(.medium).lineLimit(1).truncationMode(.middle)
            Spacer()
            Button(action: media.previousTrack) { Image(systemName: "backward.fill") }
                .buttonStyle(.plain).accessibilityLabel(tr("Previous track", "上一首"))
            Button(action: media.togglePlayPause) {
                Image(systemName: media.isPlaying == true ? "pause.fill" : "play.fill")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(media.isPlaying == true ? tr("Pause", "暂停") : tr("Play", "播放"))
            Button(action: media.nextTrack) { Image(systemName: "forward.fill") }
                .buttonStyle(.plain).accessibilityLabel(tr("Next track", "下一首"))
        }
        .onAppear { media.start() }
        .onDisappear { media.stop() }
    }
}
