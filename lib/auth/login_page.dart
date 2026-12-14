import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../core/config.dart';
import '../core/demo.dart';
import '../core/perfil.dart';
import '../core/util.dart';
import '../core/widgets.dart';

/// Cria a barbearia (com 30 dias grátis) e liga o usuário a ela como dono.
Future<String> criarBarbearia({required String nomeBarbearia, required String telefone}) async {
  final u = auth.currentUser!;
  final ref = db.collection('barbearias').doc();
  // O teste grátis é um só por conta: a marca "testes/{uid}" vai na mesma gravação e o banco recusa um segundo.
  final jaTestou = await db.collection('testes').doc(u.uid).get().then((d) => d.exists).catchError((_) => false);
  if (jaTestou) {
    throw 'Esta conta já usou o teste grátis de 30 dias. Para continuar, entre na barbearia já criada ou assine o BarberBills.';
  }
  final lote = db.batch();
  lote.set(db.collection('testes').doc(u.uid), {'barbeariaId': ref.id, 'email': u.email, 'em': FieldValue.serverTimestamp()});
  lote.set(ref, {
    'donoUid': u.uid,
    'donoEmail': u.email,
    'nome': nomeBarbearia.trim().isEmpty ? 'Minha barbearia' : nomeBarbearia.trim(),
    'telefone': telefone.trim(),
    'abre': '09:00',
    'fecha': '19:00',
    'intervalo': 30,
    'dias': [2, 3, 4, 5, 6],
    'trialInicio': FieldValue.serverTimestamp(),
    'trialAte': Timestamp.fromDate(DateTime.now().add(const Duration(days: diasTeste))),
    'assinaturaAte': null,
    'proximaComanda': 1001,
    'criadoEm': FieldValue.serverTimestamp(),
  });
  await lote.commit();
  await usersRef.doc(u.uid).set({'role': 'dono', 'barbeariaId': ref.id}, SetOptions(merge: true));
  return ref.id;
}

/// Login com a conta da Apple: só aparece depois de configurado na Apple e no Firebase.
const loginAppleAtivo = false;

/// Tela de entrada dos dois apps.
/// [pro] = BarberBills Pro (barbearia); senão, app BarberBills do cliente.
class LoginPage extends StatefulWidget {
  final bool pro;
  final bool barbeiro; // entrada do barbeiro da equipe (não cria barbearia)
  final bool podeTrocarPerfil; // app único: mostra "Trocar perfil"
  const LoginPage({super.key, required this.pro, this.barbeiro = false, this.podeTrocarPerfil = false});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _form = GlobalKey<FormState>();
  final _nome = TextEditingController();
  final _barbearia = TextEditingController();
  final _tel = TextEditingController();
  final _email = TextEditingController();
  final _senha = TextEditingController();
  bool _cadastro = false;
  bool _ocupado = false;
  bool _verSenha = false;

  String _erroAuth(FirebaseAuthException e) => switch (e.code) {
        'invalid-email' => 'E-mail inválido.',
        'user-not-found' || 'wrong-password' || 'invalid-credential' =>
          'E-mail ou senha incorretos. Se você já usa este e-mail em outro perfil (cliente, barbearia ou barbeiro), a senha é a mesma.',
        'email-already-in-use' || 'ja-tem-cadastro' =>
          'Este e-mail já tem cadastro (em outro perfil). Digite a mesma senha que você já usa para entrar também neste perfil, ou toque em "Esqueci minha senha".',
        'weak-password' => 'Senha fraca: use pelo menos 6 caracteres.',
        'network-request-failed' => 'Sem internet. Verifique a conexão.',
        _ => 'Erro: ${e.message ?? e.code}',
      };

  Future<void> _enviar() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _ocupado = true);
    try {
      if (!_cadastro) {
        await auth.signInWithEmailAndPassword(email: _email.text.trim(), password: _senha.text);
        return;
      }
      final UserCredential cred;
      try {
        cred = await auth.createUserWithEmailAndPassword(email: _email.text.trim(), password: _senha.text);
      } on FirebaseAuthException catch (e) {
        if (e.code != 'email-already-in-use') rethrow;
        // O mesmo e-mail pode ter vários perfis: com a senha certa, entra também neste perfil.
        try {
          await auth.signInWithEmailAndPassword(email: _email.text.trim(), password: _senha.text);
        } on FirebaseAuthException {
          throw FirebaseAuthException(code: 'ja-tem-cadastro');
        }
        if (widget.pro && !widget.barbeiro) {
          final uid = auth.currentUser!.uid;
          final temBarbearia = (await db.collection('barbearias').where('donoUid', isEqualTo: uid).limit(1).get()).docs.isNotEmpty;
          if (!temBarbearia) await criarBarbearia(nomeBarbearia: _barbearia.text, telefone: _tel.text);
        }
        if (mounted) {
          final perfil = widget.barbeiro ? 'Barbeiro' : (widget.pro ? 'Barbearia' : 'Cliente');
          aviso(context, 'Este e-mail já tinha cadastro: você entrou com ele no perfil $perfil.');
        }
        return;
      }
      await cred.user!.updateDisplayName(_nome.text.trim());
      await usersRef.doc(cred.user!.uid).set({
        'nome': _nome.text.trim(),
        'email': _email.text.trim(),
        'telefone': _tel.text.trim(),
        'role': 'cliente',
        'criadoEm': FieldValue.serverTimestamp(),
      });
      if (widget.pro && !widget.barbeiro) {
        // Barbeiro convidado por uma barbearia: não cria barbearia nova (o app mostra o convite).
        var convidado = false;
        // App único: o convite de barbeiro fica no perfil "Barbeiro"; aqui sempre cria a barbearia.
        if (!widget.podeTrocarPerfil) {
          try {
            convidado = (await convitesRef.doc(_email.text.trim().toLowerCase()).get()).exists;
          } catch (_) {}
        }
        if (!convidado) {
          await criarBarbearia(nomeBarbearia: _barbearia.text, telefone: _tel.text);
        }
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) aviso(context, _erroAuth(e));
    } catch (e) {
      if (mounted) aviso(context, 'Não foi possível concluir: $e');
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  /// Entrar com a conta Google ou Apple. A conta é a mesma do e-mail: quem já tem cadastro com senha
  /// e entra com o Google do mesmo e-mail cai na mesma conta. Barbearia nova é cadastrada na tela seguinte.
  Future<void> _social(String qual) async {
    setState(() => _ocupado = true);
    try {
      final AuthProvider p = qual == 'apple'
          ? (AppleAuthProvider()
            ..addScope('email')
            ..addScope('name'))
          : (GoogleAuthProvider()
            ..addScope('email')
            ..setCustomParameters({'prompt': 'select_account'}));
      final cred = kIsWeb ? await auth.signInWithPopup(p) : await auth.signInWithProvider(p);
      final u = cred.user;
      if (u == null) return;
      final ref = usersRef.doc(u.uid);
      final jaTem = await ref.get().then((d) => d.exists).catchError((_) => true);
      if (!jaTem) {
        await ref.set({
          'nome': (u.displayName ?? '').trim(),
          'email': (u.email ?? '').toLowerCase(),
          'telefone': '',
          'role': 'cliente',
          'criadoEm': FieldValue.serverTimestamp(),
        });
      }
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      final nome = qual == 'apple' ? 'Apple' : 'Google';
      switch (e.code) {
        case 'popup-closed-by-user' || 'cancelled-popup-request' || 'web-context-canceled' || 'canceled' || 'user-cancelled':
          break;
        case 'account-exists-with-different-credential':
          aviso(context, 'Este e-mail já tem cadastro com senha. Entre com e-mail e senha (ou toque em "Esqueci a senha").');
        case 'operation-not-allowed':
          aviso(context, 'O login com $nome ainda não foi ativado. Entre com e-mail e senha por enquanto.');
        case 'popup-blocked':
          aviso(context, 'O navegador bloqueou a janela do $nome. Permita pop-ups para este site e tente de novo.');
        default:
          aviso(context, _erroAuth(e));
      }
    } catch (e) {
      if (mounted) aviso(context, 'Não foi possível entrar: $e');
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Widget _botoesSociais() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            backgroundColor: Colors.white,
            foregroundColor: const Color(0xFF1F1F1F),
            side: const BorderSide(color: Color(0xFFDADCE0)),
            minimumSize: const Size.fromHeight(50),
          ),
          onPressed: _ocupado ? null : () => _social('google'),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Container(
              width: 24,
              height: 24,
              alignment: Alignment.center,
              decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFFF1F3F4)),
              child: const Text('G', style: TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF4285F4), fontSize: 15)),
            ),
            const SizedBox(width: 10),
            const Text('Continuar com Google', style: TextStyle(fontWeight: FontWeight.w700)),
          ]),
        ),
        if (loginAppleAtivo) ...[
          const SizedBox(height: 10),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: Colors.black, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(50)),
            onPressed: _ocupado ? null : () => _social('apple'),
            icon: const Icon(Icons.apple, size: 24),
            label: const Text('Continuar com Apple', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
        const SizedBox(height: 16),
        Row(children: [
          Expanded(child: Divider(color: linhaCor)),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Text('ou com e-mail', style: TextStyle(color: textoSuave, fontSize: 12.5))),
          Expanded(child: Divider(color: linhaCor)),
        ]),
        const SizedBox(height: 16),
      ]);

  Future<void> _demo() async {
    setState(() => _ocupado = true);
    try {
      await entrarDemonstracao();
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        aviso(context, e.code == 'operation-not-allowed' || e.code == 'admin-restricted-operation'
            ? 'Ative o login "Anônimo" no Firebase (Authentication > Sign-in method) para usar a demonstração.'
            : _erroAuth(e));
      }
    } catch (e) {
      if (mounted) aviso(context, 'Não foi possível abrir a demonstração: $e');
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Future<void> _esqueci() async {
    final email = _email.text.trim();
    if (!email.contains('@')) return aviso(context, 'Digite seu e-mail acima e toque de novo em "Esqueci a senha".');
    try {
      await auth.sendPasswordResetEmail(email: email);
      if (mounted) aviso(context, 'Enviamos um link para redefinir a senha em $email.');
    } on FirebaseAuthException catch (e) {
      if (mounted) aviso(context, _erroAuth(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final titulo = widget.barbeiro
        ? (_cadastro ? 'Crie seu acesso de barbeiro' : 'Área do barbeiro')
        : widget.pro
            ? (_cadastro ? 'Cadastre sua barbearia' : (widget.podeTrocarPerfil ? 'Área da barbearia' : 'BarberBills Pro'))
            : (_cadastro ? 'Crie sua conta' : (widget.podeTrocarPerfil ? 'Área do cliente' : 'BarberBills'));
    final sub = widget.barbeiro
        ? 'Use o mesmo e-mail que o dono da barbearia cadastrou para você. Seu acesso é grátis.'
        : widget.pro
        ? (_cadastro
            ? 'Agenda, comandas, caixa, estoque e financeiro num só app. 30 dias grátis, depois planos a partir de R\$ 14,90/mês.'
            : 'Gestão completa para a sua barbearia.')
        : 'Agende seu horário na sua barbearia favorita. Grátis.';
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: gradMarca, begin: Alignment.topCenter, end: Alignment.bottomCenter),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(22),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Form(
                  key: _form,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Center(
                      child: LogoMarca(largura: 300),
                    ),
                    const SizedBox(height: 14),
                    if (widget.podeTrocarPerfil) ...[const SeloPerfil(), const SizedBox(height: 14)],
                    Text(titulo, textAlign: TextAlign.center, style: TextStyle(color: textoApp, fontSize: 24, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    Text(sub, textAlign: TextAlign.center, style: TextStyle(color: textoSuave)),
                    const SizedBox(height: 18),
                    _botoesSociais(),
                    if (_cadastro) ...[
                      TextFormField(
                        controller: _nome,
                        textCapitalization: TextCapitalization.words,
                        decoration: rotulo('Seu nome'),
                        validator: (v) => (v ?? '').trim().isEmpty ? 'Informe o nome' : null,
                      ),
                      espaco,
                      if (widget.pro && !widget.barbeiro) ...[
                        TextFormField(
                          controller: _barbearia,
                          textCapitalization: TextCapitalization.words,
                          decoration: rotulo('Nome da barbearia', ajuda: widget.podeTrocarPerfil ? null : 'É barbeiro convidado? Pode deixar em branco.'),
                        ),
                        espaco,
                      ],
                      TextFormField(controller: _tel, keyboardType: TextInputType.phone, decoration: rotulo('Telefone / WhatsApp')),
                      espaco,
                    ],
                    TextFormField(
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      decoration: rotulo('E-mail'),
                      validator: (v) => (v ?? '').contains('@') ? null : 'E-mail inválido',
                    ),
                    espaco,
                    TextFormField(
                      controller: _senha,
                      obscureText: !_verSenha,
                      decoration: InputDecoration(
                        labelText: 'Senha',
                        suffixIcon: IconButton(
                          icon: Icon(_verSenha ? Icons.visibility_off : Icons.visibility),
                          onPressed: () => setState(() => _verSenha = !_verSenha),
                        ),
                      ),
                      validator: (v) => (v ?? '').length < 6 ? 'Mínimo de 6 caracteres' : null,
                    ),
                    const SizedBox(height: 18),
                    FilledButton(
                      onPressed: _ocupado ? null : _enviar,
                      child: _ocupado
                          ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: corSobreAcao))
                          : Text(_cadastro ? (widget.pro && !widget.barbeiro ? 'Começar teste grátis' : 'Criar conta') : 'Já tenho cadastro — entrar'),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(backgroundColor: superficie),
                      onPressed: () => setState(() => _cadastro = !_cadastro),
                      child: Text(_cadastro ? 'Já tenho cadastro' : 'Criar uma conta'),
                    ),
                    if (!_cadastro)
                      TextButton(
                        onPressed: _esqueci,
                        child: Text('Esqueci a senha', style: TextStyle(color: textoApp)),
                      ),
                    if (widget.pro && !widget.barbeiro && !_cadastro) ...[
                      const SizedBox(height: 6),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: superficie, foregroundColor: douradoTexto, side: BorderSide(color: dourado)),
                        onPressed: _ocupado ? null : _demo,
                        icon: const Icon(Icons.play_circle_outline),
                        label: const Text('Ver demonstração (dados de exemplo)'),
                      ),
                      const SizedBox(height: 4),
                      Text('Abre uma barbearia fictícia completa, sem cadastro.',
                          textAlign: TextAlign.center, style: TextStyle(color: textoSuave, fontSize: 12)),
                    ],
                    if (widget.podeTrocarPerfil) ...[
                      const SizedBox(height: 14),
                      const Center(child: BotaoTrocarPerfil()),
                    ],
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
