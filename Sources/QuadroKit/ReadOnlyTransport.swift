/// A device that can be read and not written: reads and status reports
/// pass through, and every set of a feature report and every output report
/// (the save) is refused here, so the transport underneath never sees one.
public struct ReadOnlyTransport: QuadroTransport {
  /// What a refused set or save throws.
  public static let refusal = TransportError.rejected("read-only")

  private let transport: any QuadroTransport

  public init(_ transport: any QuadroTransport) {
    self.transport = transport
  }

  public func getFeatureReport(id: UInt8, length: Int) async throws -> [UInt8] {
    try await transport.getFeatureReport(id: id, length: length)
  }

  public func setFeatureReport(_ bytes: [UInt8]) async throws {
    throw Self.refusal
  }

  public func setOutputReport(_ bytes: [UInt8]) async throws {
    throw Self.refusal
  }

  public func statusReports() async -> AsyncThrowingStream<[UInt8], any Error> {
    await transport.statusReports()
  }
}

/// The devices of another provider, each behind a `ReadOnlyTransport`.
public struct ReadOnlyDeviceProvider: QuadroDeviceProvider {
  private let provider: any QuadroDeviceProvider

  public init(_ provider: any QuadroDeviceProvider) {
    self.provider = provider
  }

  public func attachedDevices() async -> AsyncStream<[AttachedDevice]> {
    let lists = await provider.attachedDevices()
    let (stream, continuation) = AsyncStream.makeStream(
      of: [AttachedDevice].self, bufferingPolicy: .bufferingNewest(1))
    let forwarding = Task {
      for await devices in lists {
        continuation.yield(
          devices.map {
            AttachedDevice(
              id: $0.id, transport: ReadOnlyTransport($0.transport), attachment: $0.attachment)
          })
      }
      continuation.finish()
    }
    continuation.onTermination = { _ in forwarding.cancel() }
    return stream
  }
}
