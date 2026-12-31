import AVFAudio
import TinyASR

/// One resampler per take. The last call with nil drains its delayed samples.
struct TinyConverter {
  static let sampleRate = 16_000

  private let converter: AVAudioConverter

  init(sampleRate: Double) throws {
    guard let input = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
      let output = AVAudioFormat(
        standardFormatWithSampleRate: Double(Self.sampleRate),
        channels: 1
      ),
      let converter = AVAudioConverter(from: input, to: output)
    else {
      throw TinyASRError.invalidPCM
    }

    self.converter = converter
  }

  func convert(_ samples: [Float]?) throws -> [Float] {
    var pending = try samples.map(inputBuffer)
    guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: 4096),
      let channel = output.floatChannelData?[0]
    else {
      throw TinyASRError.invalidPCM
    }

    var converted: [Float] = []
    while true {
      let status = converter.convert(to: output, error: nil) { _, status in
        if let input = pending {
          pending = nil
          status.pointee = .haveData
          return input
        }

        status.pointee = samples == nil ? .endOfStream : .noDataNow
        return nil
      }

      guard status != .error, pending == nil else {
        throw TinyASRError.invalidPCM
      }

      // The conversion filter can overshoot the native decoder's input range.
      for sample in UnsafeBufferPointer(start: channel, count: Int(output.frameLength)) {
        guard sample.isFinite else {
          throw TinyASRError.invalidPCM
        }

        converted.append(min(1, max(-1, sample)))
      }

      if status != .haveData {
        return converted
      }
    }
  }
}

// MARK: - Input

extension TinyConverter {
  private func inputBuffer(_ samples: [Float]) throws -> AVAudioPCMBuffer {
    let frames = AVAudioFrameCount(samples.count)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: converter.inputFormat, frameCapacity: frames),
      let channel = buffer.floatChannelData?[0]
    else {
      throw TinyASRError.invalidPCM
    }

    buffer.frameLength = frames
    channel.update(from: samples, count: samples.count)
    return buffer
  }
}
