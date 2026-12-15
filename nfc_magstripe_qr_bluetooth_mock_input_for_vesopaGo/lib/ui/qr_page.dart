/// A card as a QR, for Go's camera: in any card sheet Go offers "Scan the
/// code with the camera", and the code is the card's number, as on a Wallet
/// pass. Works with no Bluetooth or network at all.
library;

import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../sim/cards.dart';

class QrPage extends StatelessWidget {
  const QrPage({super.key, required this.card});
  final TestCard card;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(backgroundColor: Colors.white, foregroundColor: Colors.black, title: Text(kindLabel(card.kind))),
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              QrImageView(data: card.number, size: 280, backgroundColor: Colors.white, padding: const EdgeInsets.all(12)),
              const SizedBox(height: 16),
              Text(card.number, style: const TextStyle(color: Colors.black, fontSize: 26, fontFamily: 'monospace', letterSpacing: 2)),
              const SizedBox(height: 4),
              Text(card.subtitle, style: const TextStyle(color: Colors.black54)),
              const SizedBox(height: 20),
              const Text('In Vesopa Go: open the card sheet, then "Scan the code with the camera".',
                  textAlign: TextAlign.center, style: TextStyle(color: Colors.black87)),
            ]),
          ),
        ),
      ),
    );
  }
}
