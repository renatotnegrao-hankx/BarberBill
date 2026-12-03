import 'app_base.dart';
import 'firebase_options.dart';
import 'cliente/cliente_app.dart';

/// BarberBills — app grátis do cliente.
Future<void> main() => iniciarApp(firebase: DefaultFirebaseOptions.cliente, titulo: 'BarberBills', home: const ClienteGate());
