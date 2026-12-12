import AppKit
import ImageDecodeXPC
import Postbox
import SwiftSignalKit

private let regramHistoryImageQueue = Queue(name: "regram.history.images", qos: .utility)

func regramPrepareHistoryImages(_ load: @escaping () -> [Int: Data], shouldLoad: @escaping () -> Bool) -> Signal<[Int: NSImage], NoError> {
    Signal { subscriber in
        var images: [Int: NSImage] = [:]
        if shouldLoad() {
            for (index, data) in load() {
                guard shouldLoad() else { break }
                if let image = NSImage(isolatedData: data) { images[index] = image }
            }
        }
        subscriber.putNext(images)
        subscriber.putCompletion()
        return EmptyDisposable
    } |> runOn(regramHistoryImageQueue)
}

func regramLoadHistoryImage(path: String, maximumBytes: Int, shouldLoad: @escaping () -> Bool) -> Signal<(Data, NSImage)?, NoError> {
    Signal { subscriber in
        guard shouldLoad(), maximumBytes > 0,
              let reader = MediaBoxContent.reader(path: path),
              reader.contentSize <= Int64(maximumBytes),
              let data = reader.readAll(),
              data.count <= maximumBytes, shouldLoad(), let image = NSImage(isolatedData: data) else {
            subscriber.putNext(nil)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        subscriber.putNext((data, image))
        subscriber.putCompletion()
        return EmptyDisposable
    } |> runOn(regramHistoryImageQueue)
}
