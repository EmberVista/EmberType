import Foundation
import AVFoundation
import AudioToolbox

class AudioProcessor {
    struct AudioFormat {
        static let targetSampleRate: Double = 16000.0
        static let targetChannels: UInt32 = 1
        static let targetBitDepth: UInt32 = 16
    }
    
    enum AudioProcessingError: LocalizedError {
        case invalidAudioFile
        case conversionFailed
        case exportFailed
        case unsupportedFormat
        case sampleExtractionFailed
        
        var errorDescription: String? {
            switch self {
            case .invalidAudioFile:
                return "The audio file is invalid or corrupted"
            case .conversionFailed:
                return "Failed to convert the audio format"
            case .exportFailed:
                return "Failed to export the processed audio"
            case .unsupportedFormat:
                return "The audio format is not supported"
            case .sampleExtractionFailed:
                return "Failed to extract audio samples"
            }
        }
    }
    
    /// Use a single Core Audio converter for the entire file, including the
    /// final partial block. This is also the path for system-audio captures.
    func processAudioToSamples(_ url: URL) async throws -> [Float] {
        try Task.checkCancellation()
        var ref: ExtAudioFileRef?
        guard ExtAudioFileOpenURL(url as CFURL, &ref) == noErr, let file = ref else {
            throw AudioProcessingError.invalidAudioFile
        }
        defer { ExtAudioFileDispose(file) }

        var source = AudioStreamBasicDescription()
        var sourceSize = UInt32(MemoryLayout.size(ofValue: source))
        guard ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileDataFormat,
                                      &sourceSize, &source) == noErr,
              source.mChannelsPerFrame > 0 else {
            throw AudioProcessingError.invalidAudioFile
        }
        // Request each channel. Automatic mono conversion can silently
        // discard the right-hand microphone on an unlabelled stereo file.
        let channels = Int(source.mChannelsPerFrame)
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                         sampleRate: AudioFormat.targetSampleRate,
                                         channels: source.mChannelsPerFrame,
                                         interleaved: false) else {
            throw AudioProcessingError.unsupportedFormat
        }
        var spec = format.streamDescription.pointee
        let specSize = UInt32(MemoryLayout.size(ofValue: spec))
        guard ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat,
                                      specSize, &spec) == noErr else {
            throw AudioProcessingError.unsupportedFormat
        }
        let blockSize: AVAudioFrameCount = 16_384
        guard let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: blockSize),
              let channelData = block.floatChannelData else {
            throw AudioProcessingError.conversionFailed
        }

        var samples: [Float] = []
        var peak: Float = 0
        while true {
            try Task.checkCancellation()
            var frames = blockSize
            block.frameLength = frames
            guard ExtAudioFileRead(file, &frames, block.mutableAudioBufferList) == noErr,
                  frames <= blockSize else {
                throw AudioProcessingError.conversionFailed
            }
            if frames == 0 { break }
            for index in 0..<Int(frames) {
                var sum: Float = 0
                for channel in 0..<channels { sum += channelData[channel][index] }
                let sample = sum / Float(channels)
                guard sample.isFinite else { throw AudioProcessingError.invalidAudioFile }
                peak = max(peak, abs(sample))
                samples.append(sample)
            }
        }
        guard !samples.isEmpty else { throw AudioProcessingError.sampleExtractionFailed }
        // One gain across the recording preserves quiet and loud passages.
        if peak > 0 {
            for index in samples.indices { samples[index] /= peak }
        }
        return samples
    }

    func saveSamplesAsWav(samples: [Float], to url: URL) throws {
        guard !samples.isEmpty, let count = AVAudioFrameCount(exactly: samples.count),
              samples.allSatisfy(\.isFinite) else {
            throw AudioProcessingError.invalidAudioFile
        }
        let outputFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: AudioFormat.targetSampleRate,
            channels: AudioFormat.targetChannels,
            interleaved: true
        )

        guard let outputFormat = outputFormat else {
            throw AudioProcessingError.unsupportedFormat
        }

        let buffer = AVAudioPCMBuffer(
            pcmFormat: outputFormat,
            frameCapacity: count
        )
        
        guard let buffer = buffer else {
            throw AudioProcessingError.conversionFailed
        }
        
        guard let output = buffer.int16ChannelData?[0] else {
            throw AudioProcessingError.conversionFailed
        }
        for (index, value) in samples.enumerated() {
            output[index] = Int16(max(-1, min(1, value)) * Float(Int16.max))
        }
        buffer.frameLength = count

        // Create audio file
        let audioFile = try AVAudioFile(
            forWriting: url,
            settings: outputFormat.settings,
            commonFormat: .pcmFormatInt16,
            interleaved: true
        )

        try audioFile.write(from: buffer)
    }
} 

