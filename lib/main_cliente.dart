import 'app_base.dart';
import 'firebase_options.dart';
import 'cliente/cliente_app.dart';

/// BarberBill — app grátis do cliente.
Future<void> main() => iniciarApp(firebase: DefaultFirebaseOptions.cliente, titulo: 'BarberBill', home: const ClienteGate());
