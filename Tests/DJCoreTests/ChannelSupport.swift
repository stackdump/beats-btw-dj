import DJCore
import Foundation

/// A channel store in a fresh temporary folder (so no test reaches the app's own channels).
func temporaryChannelStore() -> ChannelStore {
  ChannelStore(
    directory: FileManager.default.temporaryDirectory
      .appendingPathComponent("channels-\(UUID().uuidString)", isDirectory: true))
}

func removeChannelStore(_ store: ChannelStore) {
  try? FileManager.default.removeItem(at: store.directory)
}

/// `$DJ_CHANNELS_DIR` wins when set; else `…/dj-vevr-se/channels` under Application Support.
func channelDefaultDirectoryIsRight() -> Bool {
  let d = ChannelStore.defaultDirectory.path
  if let env = ProcessInfo.processInfo.environment["DJ_CHANNELS_DIR"], !env.isEmpty {
    return d == env
  }
  return d.hasSuffix("dj-vevr-se/channels")
}
