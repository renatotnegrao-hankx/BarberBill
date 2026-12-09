import 'dart:js_interop';

@JS('window.location.replace')
external void _replace(JSString url);

/// Troca a página atual sem deixar a anterior no histórico: o "voltar" do navegador não retorna para a área logada.
void substituirPagina(String url) => _replace(url.toJS);
