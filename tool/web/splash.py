# Tela de abertura instantânea da versão web (/app): o logo aparece na hora, parado (sem esmaecer),
# e some quando o app desenha a primeira tela (login).
import sys
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
css = ('<style>html,body{margin:0;height:100%;background:#F6F6F7}'
       '#splash{position:fixed;inset:0;display:flex;align-items:center;justify-content:center;'
       'background:linear-gradient(#FFF8E6,#F6F6F7);z-index:9;pointer-events:none}'
       '#splash img{width:min(72vw,380px);height:auto}</style>')
div = ('<div id="splash"><img src="splash-logo.png" alt="BarberBills"></div>'
       '<script>function tira(){var e=document.getElementById("splash");if(e)e.remove();}window.addEventListener("flutter-first-frame",tira);setTimeout(tira,15000);</script>')
s = s.replace('</head>', css + '</head>', 1)
s = s.replace('<body>', '<body>' + div, 1)
open(p, 'w', encoding='utf-8').write(s)
