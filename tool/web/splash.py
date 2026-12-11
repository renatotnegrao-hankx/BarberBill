# Fundo da abertura da versão web (/app), sem logo: evita a tela branca enquanto o app carrega.
# Some quando o app desenha a primeira tela.
import sys
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
css = ('<style>html,body{margin:0;height:100%;background:#F6F6F7}'
       '#splash{position:fixed;inset:0;background:linear-gradient(#FFF8E6,#F6F6F7);z-index:9;pointer-events:none}</style>')
div = ('<div id="splash"></div>'
       '<script>function tira(){var e=document.getElementById("splash");if(e)e.remove();}'
       'window.addEventListener("flutter-first-frame",tira);setTimeout(tira,15000);</script>')
s = s.replace('</head>', css + '</head>', 1)
s = s.replace('<body>', '<body>' + div, 1)
open(p, 'w', encoding='utf-8').write(s)
