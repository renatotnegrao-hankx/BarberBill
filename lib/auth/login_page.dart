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
  /// Tela de entrar do app único sem perfil escolhido: no cadastro a pessoa escolhe
  /// Cliente, Barbearia ou Profissional, e esse perfil fica gravado na conta.
  final bool unificado;
  const LoginPage({super.key, required this.pro, this.barbeiro = false, this.podeTrocarPerfil = false, this.unificado = false});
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
  String? _tipo; // tela unificada: 'cliente', 'barbearia' ou 'profissional'

  /// Cadastro que cria (ou procura) salão: perfil Barbearia.
  bool get _proCadastro => widget.unificado ? _tipo == 'barbearia' : (widget.pro && !widget.barbeiro);

  /// Tela unificada: grava o perfil escolhido no aparelho e na conta.
  Future<void> _guardarPerfil() async {
    if (!widget.unificado || _tipo == null) return;
    final p = perfilDaConta(_tipo!);
    if (p != null) await escolherPerfil(p);
  }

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
    if (widget.unificado && _cadastro && _tipo == null) {
      return aviso(context, 'Escolha se você é Cliente, Barbearia ou Profissional.');
    }
    if (!_form.currentState!.validate()) return;
    setState(() => _ocupado = true);
    try {
      if (!_cadastro) {
        if (widget.unificado) perfilPedidoNoLogin = _tipo == null ? null : perfilDaConta(_tipo!);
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
        if (_proCadastro) {
          final uid = auth.currentUser!.uid;
          final temBarbearia = (await db.collection('barbearias').where('donoUid', isEqualTo: uid).limit(1).get()).docs.isNotEmpty;
          if (!temBarbearia) await criarBarbearia(nomeBarbearia: _barbearia.text, telefone: _tel.text);
        }
        await _guardarPerfil();
        if (mounted) {
          final perfil = widget.barbeiro ? 'Barbeiro' : (_proCadastro ? 'Barbearia' : (_tipo == 'profissional' ? 'Profissional' : 'Cliente'));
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
        if (widget.unificado && _tipo != null) 'perfil': _tipo,
        'criadoEm': FieldValue.serverTimestamp(),
      });
      if (_proCadastro) {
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
      await _guardarPerfil();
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
          // conta nova pela aba "Criar conta": já grava o perfil escolhido (senão o app pergunta uma vez)
          if (widget.unificado && _tipo != null) 'perfil': _tipo,
          'criadoEm': FieldValue.serverTimestamp(),
        });
        if (widget.unificado && _cadastro) await _guardarPerfil();
      }
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      final nome = qual == 'apple' ? 'Apple' : 'Google';
      switch (e.code) {
        case 'popup-closed-by-user' || 'cancelled-popup-request' || 'web-context-canceled' || 'canceled' || 'user-cancelled':
          break;
        case 'account-exists-with-different-credential':
          aviso(context, 'Este e-mail já tem cadastro com senha. Entre com e-mail e senha (ou toque em "Esqueci minha senha").');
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

  /// Botões de entrar com Google (e Apple, quando ativado), embaixo do cartão.
  Widget _botoesSociais() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Divider(color: linhaCor)),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Text('ou', style: TextStyle(color: textoSuave, fontSize: 13))),
          Expanded(child: Divider(color: linhaCor)),
        ]),
        const SizedBox(height: 14),
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            backgroundColor: Colors.white,
            foregroundColor: const Color(0xFF1F1F1F),
            side: const BorderSide(color: Color(0xFFDADCE0)),
            minimumSize: const Size.fromHeight(52),
            shape: const StadiumBorder(),
          ),
          onPressed: _ocupado
              ? null
              : () {
                  if (widget.unificado && _cadastro && _tipo == null) {
                    aviso(context, 'Escolha se você é Cliente, Barbearia ou Profissional.');
                    return;
                  }
                  if (widget.unificado) perfilPedidoNoLogin = _tipo == null ? null : perfilDaConta(_tipo!);
                  _social('google');
                },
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
            style: FilledButton.styleFrom(
                backgroundColor: Colors.black, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(52), shape: const StadiumBorder()),
            onPressed: _ocupado ? null : () => _social('apple'),
            icon: const Icon(Icons.apple, size: 24),
            label: const Text('Continuar com Apple', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ]);

  /// Abas "Entrar" / "Criar conta" no topo, como um botão dividido ao meio.
  Widget _abas() {
    Widget aba(String texto, bool cadastro) {
      final sel = _cadastro == cadastro;
      return Expanded(
        child: Semantics(
          button: true,
          selected: sel,
          label: texto,
          excludeSemantics: true,
          child: InkWell(
            onTap: _ocupado || sel ? null : () => setState(() => _cadastro = cadastro),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              height: 44,
              alignment: Alignment.center,
              color: sel ? misturar(superficie, dourado, .16) : Colors.transparent,
              child: Text(sel ? '✓ $texto' : texto,
                  style: TextStyle(color: sel ? textoApp : textoMedio, fontWeight: sel ? FontWeight.w800 : FontWeight.w600, fontSize: 15.5)),
            ),
          ),
        ),
      );
    }

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: superficie, borderRadius: BorderRadius.circular(30), border: Border.all(color: linhaCor)),
      child: Row(children: [
        aba('Entrar', false),
        Container(width: 1, height: 44, color: linhaCor),
        aba('Criar conta', true),
      ]),
    );
  }

  /// Campo com o nome em cima e fundo cinza com linha embaixo.
  Widget _campo(
    String nome,
    TextEditingController c, {
    TextInputType? teclado,
    TextCapitalization maiusculas = TextCapitalization.none,
    bool senha = false,
    String? ajuda,
    String? Function(String?)? validar,
    Iterable<String>? autofill,
    TextInputAction acao = TextInputAction.next,
  }) {
    final borda = UnderlineInputBorder(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
      borderSide: BorderSide(color: textoMedio, width: 1),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ExcludeSemantics(child: Text(nome, style: TextStyle(color: textoMedio, fontSize: 14.5))),
        const SizedBox(height: 6),
        TextFormField(
          controller: c,
          keyboardType: teclado,
          textCapitalization: maiusculas,
          obscureText: senha && !_verSenha,
          autofillHints: autofill,
          textInputAction: acao,
          onFieldSubmitted: acao == TextInputAction.done ? (_) => _ocupado ? null : _enviar() : null,
          validator: validar,
          decoration: InputDecoration(
            // O nome fica no campo só para leitores de tela (a dica é transparente).
            hintText: nome,
            hintStyle: const TextStyle(color: Colors.transparent),
            helperText: ajuda,
            filled: true,
            fillColor: superficie2,
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
            border: borda,
            enabledBorder: borda,
            focusedBorder: borda.copyWith(borderSide: BorderSide(color: dourado, width: 2)),
            errorBorder: borda.copyWith(borderSide: BorderSide(color: vermelho, width: 1.5)),
            focusedErrorBorder: borda.copyWith(borderSide: BorderSide(color: vermelho, width: 2)),
            suffixIcon: senha
                ? IconButton(
                    tooltip: _verSenha ? 'Esconder senha' : 'Mostrar senha',
                    icon: Icon(_verSenha ? Icons.visibility_off : Icons.visibility, color: textoSuave),
                    onPressed: () => setState(() => _verSenha = !_verSenha),
                  )
                : null,
          ),
        ),
      ]),
    );
  }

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
    if (!email.contains('@')) return aviso(context, 'Digite seu e-mail acima e toque de novo em "Esqueci minha senha".');
    try {
      await auth.sendPasswordResetEmail(email: email);
      if (mounted) aviso(context, 'Enviamos um link para redefinir a senha em $email.');
    } on FirebaseAuthException catch (e) {
      if (mounted) aviso(context, _erroAuth(e));
    }
  }

  /// Cadastro na tela unificada: Cliente, Barbearia ou Profissional (fica gravado na conta).
  Widget _escolhaTipo() {
    Widget opcao(String tipo, IconData icone, String titulo, String sub) {
      final sel = _tipo == tipo;
      return Expanded(
        child: Semantics(
          button: true,
          selected: sel,
          label: titulo,
          excludeSemantics: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: _ocupado ? null : () => setState(() => _tipo = tipo),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
              decoration: BoxDecoration(
                color: sel ? misturar(superficie, dourado, .14) : superficie2,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: sel ? dourado : linhaCor, width: sel ? 2 : 1),
              ),
              child: Column(children: [
                Icon(sel ? Icons.check_circle : icone, color: sel ? douradoTexto : textoSuave, size: 28),
                const SizedBox(height: 6),
                Text(titulo, textAlign: TextAlign.center, style: TextStyle(color: textoApp, fontWeight: FontWeight.w800, fontSize: 14.5)),
                const SizedBox(height: 2),
                Text(sub, textAlign: TextAlign.center, style: TextStyle(color: textoSuave, fontSize: 11.5)),
              ]),
            ),
          ),
        ),
      );
    }

    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      opcao('cliente', Icons.person_outline, 'Cliente', 'Quero agendar'),
      const SizedBox(width: 8),
      opcao('barbearia', Icons.storefront, 'Barbearia', 'Tenho um salão'),
      const SizedBox(width: 8),
      opcao('profissional', Icons.content_cut, 'Profissional', 'Atendo em salões'),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final cadastroBarbearia = _proCadastro;
    final titulo = !_cadastro
        ? 'Entrar'
        : widget.barbeiro
            ? 'Crie seu acesso de barbeiro'
            : cadastroBarbearia
                ? 'Cadastre sua barbearia'
                : 'Crie sua conta';
    final String? sub = widget.unificado && !_cadastro
        ? 'Escolha como você quer entrar.'
        : widget.unificado && _cadastro && _tipo == null
        ? 'Escolha como você vai usar o BarberBills.'
        : widget.barbeiro || (widget.unificado && _cadastro && _tipo == 'profissional')
        ? 'Use o mesmo e-mail que o salão cadastrou para você. 15 dias grátis.'
        : _cadastro
            ? (cadastroBarbearia
                ? '30 dias grátis. Depois, planos a partir de R\$ 19,90/mês.'
                : 'Agende seu horário na sua barbearia favorita. Grátis.')
            : null;
    final mostraDemo = (cadastroBarbearia || widget.unificado) && !_cadastro;
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: gradMarca, begin: Alignment.topCenter, end: Alignment.bottomCenter),
        ),
        child: SafeArea(
          child: Stack(children: [
            Center(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(20, 20, 20, mostraDemo ? 56 : 20),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Form(
                    key: _form,
                    child: AutofillGroup(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Center(child: LogoMarca(largura: 190)),
                        const SizedBox(height: 14),
                        if (widget.podeTrocarPerfil) ...[const SeloPerfil(), const SizedBox(height: 14)],
                        _abas(),
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.fromLTRB(18, 20, 18, 10),
                          decoration: BoxDecoration(
                            color: superficie,
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(color: linhaCor),
                            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .06), blurRadius: 18, offset: const Offset(0, 6))],
                          ),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            Text(titulo, style: TextStyle(color: textoApp, fontSize: 23, fontWeight: FontWeight.w800)),
                            if (sub != null) ...[
                              const SizedBox(height: 4),
                              Text(sub, style: TextStyle(color: textoSuave, fontSize: 13.5)),
                            ],
                            const SizedBox(height: 16),
                            if (widget.unificado) ...[_escolhaTipo(), const SizedBox(height: 16)],
                            if (_cadastro) ...[
                              _campo('Seu nome', _nome,
                                  maiusculas: TextCapitalization.words,
                                  autofill: const [AutofillHints.name],
                                  validar: (v) => (v ?? '').trim().isEmpty ? 'Informe o nome' : null),
                              if (cadastroBarbearia)
                                _campo(widget.unificado ? 'Nome do salão ou barbearia' : 'Nome da barbearia', _barbearia,
                                    maiusculas: TextCapitalization.words,
                                    ajuda: widget.unificado || widget.podeTrocarPerfil ? null : 'É barbeiro convidado? Pode deixar em branco.'),
                              _campo('Telefone / WhatsApp', _tel, teclado: TextInputType.phone, autofill: const [AutofillHints.telephoneNumber]),
                            ],
                            _campo('E-mail', _email,
                                teclado: TextInputType.emailAddress,
                                autofill: const [AutofillHints.email],
                                validar: (v) => (v ?? '').contains('@') ? null : 'E-mail inválido'),
                            _campo('Senha', _senha,
                                senha: true,
                                acao: TextInputAction.done,
                                autofill: [_cadastro ? AutofillHints.newPassword : AutofillHints.password],
                                validar: (v) => (v ?? '').length < 6 ? 'Mínimo de 6 caracteres' : null),
                            const SizedBox(height: 4),
                            FilledButton(
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(54),
                                shape: const StadiumBorder(),
                                textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                              ),
                              onPressed: _ocupado ? null : _enviar,
                              child: _ocupado
                                  ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: corSobreAcao))
                                  : Text(_cadastro ? (cadastroBarbearia ? 'Começar teste grátis' : 'Criar conta') : 'Entrar'),
                            ),
                            const SizedBox(height: 6),
                            if (!_cadastro)
                              Center(
                                child: TextButton(
                                  onPressed: _esqueci,
                                  child: Text('Esqueci minha senha', style: TextStyle(color: douradoTexto, fontWeight: FontWeight.w700)),
                                ),
                              )
                            else
                              const SizedBox(height: 6),
                          ]),
                        ),
                        const SizedBox(height: 18),
                        _botoesSociais(),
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
            const Positioned(top: 6, right: 6, child: SafeArea(child: BotaoTema())),
            if (mostraDemo)
              Positioned(
                right: 8,
                bottom: 6,
                child: TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: textoSuave, textStyle: const TextStyle(fontSize: 12.5)),
                  onPressed: _ocupado ? null : _demo,
                  icon: const Icon(Icons.play_circle_outline, size: 16),
                  label: const Text('Ver demonstração'),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}
