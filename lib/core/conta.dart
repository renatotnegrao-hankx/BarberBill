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
        ListTile(
          leading: const Icon(Icons.lock_reset),
          title: const Text('Trocar senha'),
          onTap: () => trocarSenha(context),
        ),
        if (perfilAtual.value != null)
          ListTile(
            leading: const Icon(Icons.swap_horiz),
            title: const Text('Trocar perfil'),
            subtitle: const Text('Entrar como cliente, barbearia ou barbeiro com este e-mail'),
            onTap: () => escolherPerfil(null),
          ),
      ]);
}
