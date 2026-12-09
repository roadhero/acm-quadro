import QuadroAppCore
import SwiftUI

/// The Lighting page of one device: the strip and its zones.
///
/// So far the page is its place in the window: a scrolling page under the
/// header and the rows about the device, which stays as it is while the
/// device is read again, and takes no input while the device is away or
/// being written. Its settings are not shown yet, and until they are the
/// page is not offered (`LightingPageOffer`).
struct LightingPage: View {
  private let device: DeviceModel
  @Environment(\.isPagePaused) private var isPagePaused

  init(device: DeviceModel) {
    self.device = device
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Metrics.groupGap) {
        // The groups of the page go here.
        EmptyView()
      }
      .padding(.horizontal, Metrics.pagePadding)
      .padding(.top, Metrics.pageTopPadding)
      .padding(.bottom, Metrics.pageBottomPadding)
      .frame(maxWidth: .infinity, alignment: .leading)
      .disabled(isPagePaused)
    }
    // Another device's page starts with a state of its own.
    .id(Route(serial: device.id, page: .lighting))
  }
}
