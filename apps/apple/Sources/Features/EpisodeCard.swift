import SwiftUI

struct EpisodeCard: View {
    let episode: Episode
    let artwork: String?
    let busy: Bool
    var opening = false
    #if os(iOS)
    var compact = false
    #endif
    let play: () -> Void
    @Environment(AppModel.self) private var model
    @State private var preview: VideoPreview?
    var body: some View {
        Group {
            #if os(tvOS)
            TVEpisodeCard(episode: episode, preview: preview, play: play) { picture }
            #elseif os(macOS)
            MacEpisodeCard(episode: episode, preview: preview, play: play) { picture }
            #else
            Button(action: play) {
                Group {
                    if compact {
                        HStack(spacing: 14) {
                            picture.frame(width: 110, height: 62).clipShape(.rect(cornerRadius: 10))
                            information
                            Spacer()
                            Image(systemName: "play.circle").font(.title2)
                        }.padding(.vertical, 8)
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            picture.aspectRatio(16 / 9, contentMode: .fit)
                            information.padding(14)
                        }.background(.primary.opacity(0.06)).clipShape(.rect(cornerRadius: 16))
                    }
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("episode-" + episode.id)
            #endif
        }
        .disabled(busy)
        .task(id: episode.url) {
            guard let videoID = episode.videoID, let core = model.core else { preview = nil; return }
            if preview?.videoId == videoID { return }
            preview = nil
            do {
                let value: VideoPreview = try await core.call(.videoInfo, ["videoId": .string(videoID)])
                try Task.checkCancellation()
                preview = value
            } catch { }
        }
    }
    private var picture: some View {
        Color.clear.overlay {
            if let url = preview?.image { CoverImage(address: url.absoluteString) }
            else { CoverImage(address: artwork) }
        }.overlay {
            if opening { Rectangle().fill(.black.opacity(0.35)).overlay { ProgressView().tint(.white) } }
        }.clipped().accessibilityHidden(true)
    }
    #if os(iOS)
    private var information: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(episode.name.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            if let title = episode.title, !title.isEmpty { Text(title).font(.headline).lineLimit(2) }
            HStack(spacing: 6) {
                Image(systemName: episode.watched == true ? "checkmark.circle.fill" : "play.fill")
                if let source = episode.sourceLabel { Text(source) }
                if let duration = preview?.durationLabel { Text(duration) }
                if episode.watched == true { Text("Прагледжана") }
            }.font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    #endif
}
