import AVFoundation
import Foundation
import SwiftSignalKit
import TelegramMediaPlayer
import RegramServices

final class RGTranscriptionAudio {
    let directory: URL
    let url: URL

    init() throws {
        self.directory = FileManager.default.temporaryDirectory.appendingPathComponent("rg-stt-audio-\(UUID().uuidString)", isDirectory: true)
        self.url = self.directory.appendingPathComponent("audio.m4a")
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: self.directory) }
}

func rgPrepareTranscriptionAudio(path: String) -> Signal<RGTranscriptionAudio, RGTranscriptionError> {
    return Signal { subscriber in
        let queue = Queue()
        let cancelled = Atomic(value: false)
        var writer: AVAssetWriter?
        var writerInput: AVAssetWriterInput?
        var didFinish = false
        queue.async {
            if cancelled.with({ $0 }) { return }
            do {
                let size = try URL(fileURLWithPath: path).resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size > 0, size < Int(Int32.max) else { throw RGTranscriptionError.invalidAudio }
                let source = SoftwareAudioSource(path: path)
                guard source.hasStream else { throw RGTranscriptionError.invalidAudio }
                let audio = try RGTranscriptionAudio()
                let assetWriter = try AVAssetWriter(outputURL: audio.url, fileType: .m4a)
                writer = assetWriter
                let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                    AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                    AVSampleRateKey: 48000,
                    AVEncoderBitRateKey: 32000,
                    AVNumberOfChannelsKey: 1
                ])
                guard assetWriter.canAdd(input) else { throw RGTranscriptionError.invalidAudio }
                assetWriter.add(input)
                writerInput = input
                guard assetWriter.startWriting() else { throw RGTranscriptionError.invalidAudio }
                assetWriter.startSession(atSourceTime: .zero)
                var sampleCount = 0
                input.requestMediaDataWhenReady(on: queue.queue) { [weak assetWriter, weak input] in
                    guard !didFinish, let assetWriter, let input else { return }
                    while input.isReadyForMoreMediaData {
                        if cancelled.with({ $0 }) {
                            didFinish = true
                            if assetWriter.status == .writing {
                                assetWriter.cancelWriting()
                            }
                            return
                        }
                        guard let sample = source.readSampleBuffer(drainRemainingFrames: true) else {
                            didFinish = true
                            guard sampleCount > 0 else {
                                if assetWriter.status == .writing {
                                    assetWriter.cancelWriting()
                                }
                                subscriber.putError(.invalidAudio)
                                return
                            }
                            if assetWriter.status == .writing {
                                input.markAsFinished()
                            } else {
                                subscriber.putError(.invalidAudio)
                                return
                            }
                            assetWriter.finishWriting { [weak assetWriter] in
                                guard !cancelled.with({ $0 }) else { return }
                                guard let assetWriter, assetWriter.status == .completed else {
                                    subscriber.putError(.invalidAudio)
                                    return
                                }
                                let bytes = (try? audio.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                                guard bytes > 0 else { subscriber.putError(.invalidAudio); return }
                                guard Int64(bytes) <= 25_000_000 else {
                                    subscriber.putError(.fileTooLarge)
                                    return
                                }
                                subscriber.putNext(audio)
                                subscriber.putCompletion()
                            }
                            return
                        }
                        guard input.append(sample) else {
                            didFinish = true
                            if assetWriter.status == .writing {
                                assetWriter.cancelWriting()
                            }
                            subscriber.putError(.invalidAudio)
                            return
                        }
                        sampleCount += 1
                    }
                }
            } catch {
                if writer?.status == .writing { writer?.cancelWriting() }
                subscriber.putError((error as? RGTranscriptionError) ?? .invalidAudio)
            }
        }
        return ActionDisposable {
            _ = cancelled.swap(true)
            queue.async {
                if !didFinish {
                    didFinish = true
                    if writer?.status == .writing { writer?.cancelWriting() }
                } else if writer?.status == .writing {
                    writer?.cancelWriting()
                }
                writerInput = nil
                writer = nil
            }
        }
    }
}
