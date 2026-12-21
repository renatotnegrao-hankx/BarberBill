import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'config.dart';
import 'perfil.dart';
import 'util.dart';
import 'widgets.dart';

/// Troca a senha da conta (a mesma senha vale para todos os perfis do e-mail).
/// Pede a senha atual para confirmar que é o dono da conta.
Future<void> trocarSenha(BuildContext context) async {
  final user = auth.currentUser;
  final email = user?.email ?? '';
  if (user == null || email.isEmpty) return;
  final atual = TextEditingController(), nova = TextEditingController(), repetir = TextEditingController();
  final form = GlobalKey<FormState>();
  var ver = false;
  var ocupado = false;
  String? erro;
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        title: const Text('Trocar senha'),
        content: Form(
          key: form,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Conta: $email', style: TextStyle(color: textoSuave, fontSize: 13)),
              Text('A nova senha vale para todos os perfis deste e-mail (cliente, barbearia e barbeiro).',
                  style: TextStyle(color: textoSuave, fontSize: 12.5)),
              espaco,
              TextFormField(
                controller: atual,
                obscureText: !ver,
                decoration: rotulo('Senha atual'),
                validator: (v) => (v ?? '').isEmpty ? 'Digite a senha atual' : null,
              ),
              espaco,
              TextFormField(
                controller: nova,
                obscureText: !ver,
                decoration: rotulo('Nova senha', ajuda: 'Pelo menos 6 caracteres'),
                validator: (v) => (v ?? '').length < 6 ? 'Use pelo menos 6 caracteres' : null,
              ),
              espaco,
              TextFormField(
                controller: repetir,
                obscureText: !ver,
                decoration: rotulo('Repita a nova senha'),
                validator: (v) => v != nova.text ? 'As senhas não são iguais' : null,
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: ver,
                onChanged: (v) => setS(() => ver = v ?? false),
                title: const Text('Mostrar senhas'),
              ),
              if (erro != null) Text(erro!, style: const TextStyle(color: vermelho)),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: ocupado ? null : () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(
            onPressed: ocupado
                ? null
                : () async {
                    if (!form.currentState!.validate()) return;
                    setS(() {
                      ocupado = true;
                      erro = null;
                    });
                    try {
                      await user.reauthenticateWithCredential(EmailAuthProvider.credential(email: email, password: atual.text));
                      await user.updatePassword(nova.text);
                      if (ctx.mounted) Navigator.pop(ctx);
                      if (context.mounted) aviso(context, 'Senha alterada.');
                    } on FirebaseAuthException catch (e) {
                      setS(() => erro = switch (e.code) {
                            'wrong-password' || 'invalid-credential' || 'user-mismatch' => 'Senha atual incorreta.',
                            'weak-password' => 'Senha fraca: use pelo menos 6 caracteres.',
                            'too-many-requests' => 'Muitas tentativas. Espere alguns minutos.',
                            'network-request-failed' => 'Sem internet. Verifique a conexão.',
                            _ => 'Não foi possível trocar: ${e.message ?? e.code}',
                          });
                    } finally {
                      if (ctx.mounted) setS(() => ocupado = false);
                    }
                  },
            child: const Text('Salvar nova senha'),
          ),
        ],
      ),
    ),
  );
}

/// Itens de conta para os menus de perfil: Trocar senha e Trocar perfil.
class ItensConta extends StatelessWidget {
  const ItensConta({super.key});
  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
        // cada opção é um item separado para o leitor de tela (não junta as duas num só)
        Semantics(
          container: true,
          child: ListTile(
            leading: const Icon(Icons.lock_reset),
            title: const Text('Trocar senha'),
            onTap: () => trocarSenha(context),
          ),
        ),
        if (perfilAtual.value != null)
          Semantics(
            container: true,
            child: ListTile(
              leading: const Icon(Icons.swap_horiz),
              title: const Text('Trocar perfil'),
              subtitle: const Text('Entrar como Cliente, Barbearia ou Profissional com este e-mail'),
              onTap: () => escolherPerfil(null),
            ),
          ),
      ]);
}

/// Exclui a conta de cliente: pede confirmação e a senha, apaga o cadastro e o login.
/// Contas que também são de barbearia ou barbeiro não são excluídas por aqui (perderiam a barbearia).
Future<void> excluirConta(BuildContext context, Map<String, dynamic> dados) async {
  final user = auth.currentUser;
  final email = user?.email ?? '';
  if (user == null || email.isEmpty) return;
  final papel = str(dados['role']);
  if (papel == 'dono' || papel == 'barbeiro') {
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Não dá para excluir por aqui'),
        content: Text(papel == 'dono'
            ? 'Este e-mail também é dono de uma barbearia. Para não perder a barbearia, peça a exclusão pelo e-mail admin@kidsbill.com.br.'
            : 'Este e-mail também está ligado a uma barbearia como barbeiro. Saia da equipe antes (perfil Barbeiro) ou peça a exclusão pelo e-mail admin@kidsbill.com.br.'),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Entendi'))],
      ),
    );
    return;
  }
  final ok1 = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      icon: const Icon(Icons.warning_amber_rounded, color: vermelho, size: 40),
      title: const Text('Excluir minha conta?'),
      content: const Text('Isso apaga seu cadastro (nome, telefone, favoritas e lembretes) e o seu login.\n\n'
          'Seus horários futuros NÃO são cancelados automaticamente: cancele-os antes, se precisar.\n\n'
          'Essa ação não pode ser desfeita.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Voltar')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: vermelho, foregroundColor: Colors.white),
          onPressed: () => Navigator.pop(c, true),
          child: const Text('Quero excluir'),
        ),
      ],
    ),
  );
  if (ok1 != true || !context.mounted) return;
  final senha = TextEditingController();
  var ocupado = false;
  String? erro;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        title: const Text('Confirme com sua senha'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Conta: $email', style: TextStyle(color: textoSuave, fontSize: 13)),
          espaco,
          TextField(controller: senha, obscureText: true, decoration: rotulo('Senha')),
          if (erro != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(erro!, style: const TextStyle(color: vermelho))),
        ]),
        actions: [
          TextButton(onPressed: ocupado ? null : () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: vermelho, foregroundColor: Colors.white),
            onPressed: ocupado
                ? null
                : () async {
                    setS(() {
                      ocupado = true;
                      erro = null;
                    });
                    try {
                      await user.reauthenticateWithCredential(EmailAuthProvider.credential(email: email, password: senha.text));
                      // tira o cadastro das barbearias favoritas
                      for (final bid in ((dados['favoritas'] as List?) ?? const []).map((e) => str(e))) {
                        try {
                          await db.collection('barbearias').doc(bid).collection('clientes').doc(user.uid).delete();
                        } catch (_) {}
                      }
                      await usersRef.doc(user.uid).delete();
                      await escolherPerfil(null);
                      await user.delete();
                      if (ctx.mounted) Navigator.pop(ctx);
                    } on FirebaseAuthException catch (e) {
                      setS(() => erro = switch (e.code) {
                            'wrong-password' || 'invalid-credential' || 'user-mismatch' => 'Senha incorreta.',
                            'too-many-requests' => 'Muitas tentativas. Espere alguns minutos.',
                            'network-request-failed' => 'Sem internet. Verifique a conexão.',
                            _ => 'Não foi possível excluir: ${e.message ?? e.code}',
                          });
                    } catch (e) {
                      setS(() => erro = 'Não foi possível excluir: $e');
                    } finally {
                      if (ctx.mounted) setS(() => ocupado = false);
                    }
                  },
            child: const Text('Excluir de vez'),
          ),
        ],
      ),
    ),
  );
}

/// Botão "Sair" grande e bem visível, e o link para excluir a conta.
class BotoesSairExcluir extends StatelessWidget {
  final Map<String, dynamic> dados;
  const BotoesSairExcluir({super.key, required this.dados});
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: vermelho, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(50)),
          onPressed: () async {
            if (await confirmar(context, 'Sair da sua conta?', ok: 'Sair')) await sairDaConta();
          },
          icon: const Icon(Icons.logout),
          label: const Text('Sair da conta', style: TextStyle(fontWeight: FontWeight.w800)),
        ),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: () => excluirConta(context, dados),
          icon: Icon(Icons.delete_forever_outlined, color: textoSuave),
          label: Text('Excluir minha conta', style: TextStyle(color: textoSuave)),
        ),
      ]);
}
