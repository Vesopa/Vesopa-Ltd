import SwiftUI
import WidgetKit

/// Vesopa Drop's live card: where an order is, on the Lock Screen of an iPhone
/// or iPad and in the Dynamic Island. The app and the server move it
/// (Runner/LiveActivities.swift); nothing here reaches the network.
@main
struct DropLiveBundle: WidgetBundle {
  var body: some Widget {
    DropLiveCard()
  }
}
