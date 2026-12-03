import 'dart:math' as math;

import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';

/// Pede permissão e devolve a posição atual do aparelho.
/// Lança uma mensagem amigável (String) quando não for possível.
Future<Position> posicaoAtual() async {
  if (!await Geolocator.isLocationServiceEnabled()) {
    throw 'Ative a localização (GPS) do celular e tente de novo.';
  }
  var perm = await Geolocator.checkPermission();
  if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
  if (perm == LocationPermission.denied) throw 'Permissão de localização negada.';
  if (perm == LocationPermission.deniedForever) {
    throw 'A localização está bloqueada para o BarberBills. Libere nas configurações do celular.';
  }
  return Geolocator.getCurrentPosition(
    locationSettings: const LocationSettings(accuracy: LocationAccuracy.medium, timeLimit: Duration(seconds: 20)),
  );
}

/// Distância em km entre dois pontos (fórmula de Haversine).
double distanciaKm(double lat1, double lng1, double lat2, double lng2) {
  const r = 6371.0;
  double rad(double g) => g * math.pi / 180;
  final dLat = rad(lat2 - lat1), dLng = rad(lng2 - lng1);
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.sin(dLng / 2) * math.sin(dLng / 2);
  return 2 * r * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}

String fmtDistancia(double km) =>
    km < 1 ? '${(km * 1000).round()} m' : '${km.toStringAsFixed(km < 10 ? 1 : 0).replaceAll('.', ',')} km';

/// Abre o Google Maps com a rota até o ponto (ou buscando o endereço).
Future<void> abrirRota({double? lat, double? lng, String endereco = ''}) async {
  final destino = (lat != null && lng != null) ? '$lat,$lng' : Uri.encodeComponent(endereco);
  await launchUrl(Uri.parse('https://www.google.com/maps/dir/?api=1&destination=$destino'),
      mode: LaunchMode.externalApplication);
}
