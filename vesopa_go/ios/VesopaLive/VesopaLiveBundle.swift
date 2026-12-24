import SwiftUI
import WidgetKit

/// The live boxes of Vesopa Go: orders, and a TV that is on.
///
/// They must be right while the phone sleeps and Vesopa Go is closed, so the
/// server starts, changes and ends them (Apple push, through Firebase), and
/// their buttons go straight to the server (LiveAct.swift).
@main
struct VesopaLiveBundle: WidgetBundle {
  var body: some Widget {
    OrdersLive()
    CastLive()
  }
}
