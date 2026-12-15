# Builds do Veto

Uma entrada por build instalado neste Mac, o mais novo em cima. O Veto mostra esta lista em
**Ajustes → Versão → O que mudou** (também no menu **Novidades…**).

Regra para quem instala (pessoa ou IA):

1. Antes de `./scripts/build-app.sh --install`, escreva em **Próximo build** o que muda para o Tiago
   e como testar. Frases curtas, em português, sem nome de arquivo nem código.
2. O `--install` troca "Próximo build" por "Build N · data", põe um "Próximo build" vazio em cima e
   coloca o arquivo dentro do app. Faça commit do `docs/BUILDS.md` junto com o resto.
3. Depois de instalar, mande a entrada no Radar (`ticker_post`, `message_type: "report"`).

Formato de cada entrada: `### O que mudou` com itens `- `, e `### Como testar` com passos `1. `.

## Próximo build

### O que mudou

### Como testar

## Build 570 · 15/12/2026 18:47

### O que mudou
- A barra do Teatro diz quem mandou, de onde e quando: "Teatro · Agente · App · Projeto · há 12 min". O título da janela separada também diz quem e de onde.
- O palco começa pelo mesmo resumo do card aberto no Foco: quem mandou, o título, "O que aconteceu", "O que precisa de você" e até 3 linhas de contexto com o nome do projeto. No máximo 60 palavras, mesmo num relatório de 2.000 palavras.
- As 5 perguntas do Roteiro continuam lá, logo abaixo do resumo ("Roteiro · pergunta 1 de 5"), com letra mais calma: só uma linha grande por tela.
- A citação que só repetia a resposta ("Este relatório não pede nada a você." duas vezes) sumiu.
- Acabou o buraco vazio no meio do palco: em 1440×900 o maior trecho vazio caiu de 255 pt (35% do palco) para 75 pt (10%).
- Em janela baixa (1024×700, texto 1,44×) o resumo e a pergunta ficam lado a lado e a resposta aparece inteira; antes só se via "PERGUNTA 1 DE 5" e os botões.
- Arquivar ou OK no Teatro mostra o próximo item com "Próximo · 2 de 3 · de Agente" por um instante, igual ao Foco. Com Reduzir movimento, só esmaece.
- Ao arquivar o último item, o Teatro não fecha mais sozinho: mostra "Tudo lido", com "Desfazer (⌘Z)" e o botão de voltar.
- Decisões em folha, protótipos locais e revisões visuais também começam dizendo quem mandou e o resumo.
- Num relatório que não pede nada, o Roteiro começa direto em "O que aconteceu?": o resumo já diz "Nada para fazer.", então a pergunta "O que você decide?" não repete isso.

### Como testar
1. Abra o Veto, vá ao Radar em Foco e clique na máscara de um relatório longo.
2. Confira a barra de cima: deve dizer "Teatro · <agente> · <app> · <projeto> · há N min".
3. Confira o palco: a primeira coisa é a linha de origem, o título e o resumo (O que aconteceu / O que precisa de você / Contexto). As perguntas vêm abaixo.
4. Diminua a janela para perto de 1024×700 e ponha o texto em 1,44× (Ajustes): o resumo e a pergunta ficam lado a lado e a resposta aparece.
5. Clique em Arquivar: o próximo item entra com "Próximo · N de M · de <agente>" no topo do palco.
6. Aperte ⌘Z: o item arquivado volta ao palco e o aviso some.
7. Arquive tudo até o fim: aparece "Tudo lido" com "Desfazer (⌘Z)". Aperte ⌘Z para trazer o último de volta.
8. Repita os passos 2, 3 e 5 na janela separada do Teatro (aberta pelo Radar flutuante).

## Build 563 · 15/12/2026 18:11

### O que mudou
- Estúdio: a conversa virou uma coluna própria à direita. Ela empurra a foto para o lado e nunca fica por cima dela. A borda esquerda da coluna muda a largura (clique duplo volta ao padrão) e a largura fica salva.
- Janela estreita (menos de 900 pt): a conversa vira uma barra fina na direita. Um clique abre a coluna; fazer uma pergunta sobre a imagem também abre.
- ⌃⌘C abre e fecha a conversa. O botão de recolher no topo da conversa deixa só a barra fina.
- O painel (Seleção, IA, Ajustes, Camadas) nunca mais flutua sobre a foto. Sem espaço, a biblioteca vira a tira fina e a conversa recolhe para a barra; se ainda faltar espaço, o botão do painel avisa que a janela está estreita.
- Zoom de verdade: a foto usa todo o espaço livre do Estúdio. Ao aumentar, ela cresce além da moldura até ocupar a área toda e depois rola.
- Pinça no trackpad e ⌘ + rolagem aumentam no ponto do cursor. Rolagem com dois dedos, espaço + arrastar ou arrastar com a ferramenta Mover (V) andam pela foto.
- Clique duplo na foto alterna entre "Ajustar" e o tamanho real. ⌘= ⌘− ⌘0 continuam iguais.
- Progresso, erros e as opções do pincel aparecem no topo, no lugar do título, e não mais sobre a foto. Com o painel aberto, o tamanho do pincel fica só no painel.
- ⌃⌘S (lista de conversas) não abre mais a lista por cima do Estúdio.

### Como testar
1. Abra o Estúdio com uma foto, numa janela larga (1280 pt ou mais). Clique no botão da conversa (ou ⌃⌘C): a conversa abre numa coluna à direita e a foto encolhe ao lado, sem nada por cima.
2. Arraste a borda esquerda da conversa para alargar e estreitar. Feche e abra de novo: a largura volta igual.
3. Estreite a janela para uns 960 pt com o painel aberto: o painel fica numa coluna, a conversa vira a barra fina, e a foto continua livre.
4. Clique na barra fina: a conversa abre como coluna e a foto vai para o lado.
5. Faça uma pinça sobre um ponto da foto: o zoom cresce naquele ponto e a foto passa a ocupar a área toda. Role com dois dedos para andar pela foto.
6. Dê clique duplo na foto: vai para o tamanho real no ponto clicado. Clique duplo de novo: volta a "Ajustar". ⌘0 também volta.
7. Escolha o pincel (B) com o painel fechado: o tamanho e "Limpar" aparecem no topo. Abra o painel: somem do topo e ficam no painel.
8. Ligue "Antes e depois" e aumente o zoom: a alça da cortina continua visível no meio da parte que aparece.

## Build 557 · 15/12/2026 17:59

### O que mudou
- Zoom em página HTML no visualizador grande: o ponto sob o cursor fica parado mesmo com o Mac ocupado. Antes, num Mac carregado, a página às vezes "escorregava" uns 30 pt um instante depois do pinch.
- Se você rolar, clicar ou digitar logo depois do zoom, a página fica onde você deixou: o MiniBox nunca puxa de volta.
- Todo cartão do Foco (o da frente, os laterais e os pequenos de baixo) agora diz **quem mandou, de onde veio e quando**: "Agente Exemplo · T3 Code · Projeto Horta · há 12 min". A mesma linha aparece no topo do cartão aberto. Quando falta alguma parte, aparece só o que existe; sem nada, aparece "Origem desconhecida".
- O horário é em palavras: "agora", "há 12 min", "há 3 h", "ontem 18:40", depois a data.
- Em cartão estreito a linha tira partes inteiras (primeiro o app, depois o projeto), nunca corta uma palavra no meio.
- Abrir um cartão agora mostra **só o resumo** (até 60 palavras): "O que aconteceu", "O que precisa de você" (ou "Nada para fazer.") e até 3 linhas de contexto que dizem o projeto e o assunto.
- Embaixo do resumo há dois botões: **Mais contexto** (capítulos fechados, um toque abre cada um, e as ferramentas Resumo, Passo a passo, Perguntar, Original) e **Texto original** (o texto inteiro, só quando você pede).
- Corrigido: um clique em "Original" fazia todo relatório seguinte do mesmo agente abrir como texto inteiro. Agora cada cartão abre sempre no resumo.
- Ao **Arquivar** no Foco, o cartão sai com um movimento curto para cima e o próximo da fila entra na frente com a etiqueta "Próximo · 2 de 5 · de Agente Compras" por 1,5 s. Antes o Foco voltava para o primeiro cartão sem aviso.
- Quando a fila acaba, o Foco mostra "Tudo lido" com uma frase calma.
- Desfazer continua funcionando: o cartão arquivado volta para a frente e a etiqueta some.
- Com "Reduzir movimento" ligado no Mac, os cartões só aparecem e somem, sem deslizar.

### Como testar
1. No Chat, abra uma página HTML no visualizador grande e faça a pinça sobre uma palavra: ela fica embaixo do cursor, mesmo com o Mac ocupado.
2. Logo depois do zoom, role a página: ela fica onde você deixou.
3. Abra o Radar no modo Foco com pelo menos 3 cartões que pedem resposta.
4. Olhe o cartão da frente: acima do título deve aparecer "agente · app · projeto · há N min".
5. Passe para o segundo cartão com → e clique em Arquivar (ou tecla E).
6. Confira: o cartão sai para cima, o seguinte entra e mostra "Próximo · 2 de N · de <agente>" por um instante; o contador no topo diz o mesmo número.
7. Clique em Desfazer: o cartão arquivado volta para a frente.
8. Abra um relatório longo: deve aparecer só o resumo com "O que aconteceu", "O que precisa de você" e "Contexto".
9. Clique em "Mais contexto": aparecem os capítulos fechados; clique em um para abrir.
10. Clique em "Texto original": aparece o texto inteiro. Abra outro relatório do mesmo agente: ele abre de novo no resumo.
11. Arquive todos os cartões do Foco: deve aparecer "Tudo lido".

## Build 545 · 15/12/2026 17:32

### O que mudou
- Uma página HTML aberta no visualizador grande agora amplia com a pinça do trackpad, igual a uma imagem. Antes a pinça não fazia nada numa página.
- A pinça amplia em volta do ponto onde está o cursor: o que está embaixo do cursor fica no mesmo lugar.
- ⌘ + rolagem também amplia a página, com o mesmo passo de uma imagem.
- ⌘+, ⌘−, ⌘0, os botões − % + e "Ajustar à tela" usam as mesmas paradas (25% a 800%) e o mesmo número de zoom das imagens e diagramas.
- Acima de 100% a página cresce como uma figura e pode ser arrastada para os lados, sem quebrar as linhas de novo. O texto continua nítido, porque o WebKit desenha a página de novo no novo tamanho.
- ⌘0 volta a página ao tamanho que cabe na tela (100%).
- Com "Reduzir movimento" ligado no macOS, o zoom muda na hora, sem animação. Desligado, ⌘+ e ⌘− fazem uma transição curta.
- Se você rolar a página logo depois de ampliar, a sua rolagem vale: o visualizador não puxa a página de volta.
- Quando um agente manda várias decisões em texto numerado, sem a folha de decisões, o Radar agora mostra essas decisões na mesma folha nativa de uma folha de decisões de verdade: D1, D2, D3…, com a recomendação, o texto do agente e os botões Sim, Não e Mudar.
- Uma linha discreta acima da folha diz que o agente mandou em texto e que o MiniBox organizou para você responder ali.
- O aviso antigo "Este agente enviou N decisões em texto sem botões nativos… Decida na página dele" saiu. O Radar não pede mais para você confirmar em outra página.
- O botão no fim da folha diz quantas decisões faltam ("4 decisões pendentes") e vira "Enviar 4 respostas" quando todas estão respondidas. Nada sai antes desse toque.
- O agente recebe as respostas no mesmo formato de uma folha de verdade, com a marca de que o MiniBox converteu o texto. Funciona em cartão sem pergunta e em cartão que só tinha "Enviar dúvida".
- Nesses cartões, a Lista e o Foco mostram "Responder" (abre a folha) em vez de "Enviar dúvida" com um clique, e a barra de baixo não repete o "Enviar dúvida".
- Quando o agente não deu recomendação para um item, nenhum botão daquele item aparece como "Recomendado".
- O agente que manda decisões em texto recebe uma nota só para ele, uma vez por dia no máximo, com o formato certo e um exemplo. Essa nota não aparece no seu Radar e nunca conta como resposta sua.
- O Teatro agora abre dentro da janela do Veto. Ele virou a sexta lente do Radar, ao lado de Lista, Colunas, Foco, Novidades e Caminhos, com a tecla 6.
- Cada card do Foco tem uma máscara de teatro. No card da frente ela fica sempre visível, no canto de baixo à direita; nos cards dos lados ela aparece quando o mouse passa por cima. Um clique leva aquele card para o Teatro, na mesma janela.
- O ícone de teatro da barra de cima, o ⌘⇧T, o comando de voz e o card destacado na mesa também abrem o Teatro dentro da janela, enquanto o Radar está na tela.
- Esc, a seta de voltar ou outra lente levam de volta à lente de onde você veio, no mesmo card do Foco.
- Respostas, o "Enviando… Desfazer", o mapa dos itens, OK, Arquivar e a conversa funcionam como no Teatro em janela separada.
- A janela flutuante do Radar continua abrindo o Teatro em outra janela, como antes.
- Numa janela estreita (ou com o texto grande), a barra do Teatro usa duas linhas para nada ficar cortado.
- O Teatro dizia "1 trechos"; agora diz "1 trecho".

### Como testar

1. No Chat, peça uma página HTML (por exemplo: "monte uma página com um relatório de pedalada, com uma tabela").
2. Clique em Expandir (ou dê duplo clique na barra da página) para abrir o visualizador grande.
3. Ponha o cursor sobre uma palavra do lado direito da página e faça a pinça para ampliar: a palavra deve ficar embaixo do cursor e o número na barra deve subir (por exemplo, 200%).
4. Segure ⌘ e role no trackpad sobre a página: ela amplia e reduz em volta do cursor.
5. Aperte ⌘+ e ⌘− algumas vezes: o número da barra passa por 125%, 150%, 200% e o meio da página fica parado.
6. Aperte ⌘0: a página volta a caber na tela e a barra mostra 100%.
7. Em Ajustes do Sistema → Acessibilidade → Tela, ligue "Reduzir movimento" e repita o passo 5: o zoom muda na hora.
8. Peça a um agente de teste que mande pelo Radar 3 ou 4 decisões numeradas em texto, com "Recomendo sim" ou "Recomendo não" em cada uma, sem usar a folha de decisões.
9. Abra o cartão na Lista: as decisões aparecem como D1, D2, D3… na folha nativa, com a linha discreta acima.
10. Confira que não existe mais a frase "Decida na página dele" nem o botão "Abrir página externa".
11. Toque no botão do fim antes de responder tudo: ele mostra quantas faltam e nada é enviado.
12. Responda cada decisão (use "Mudar…" em uma e escreva o que quer) e toque em "Enviar N respostas".
13. Peça ao agente para ler o ticker_inbox: ele deve ver decision_answers com D1, D2…, converted_from_text e a lista que liga cada D ao número e título dele.
14. Peça ao agente que mande outro cartão em texto no mesmo dia: ele recebe o aviso no envio, mas não uma segunda nota no inbox.
15. Abra o Veto, vá ao Radar e escolha a lente Foco.
16. Clique na máscara de teatro no canto de baixo do card da frente: o Teatro abre na mesma janela, com a lente Teatro marcada.
17. Aperte Esc: você volta ao Foco, no mesmo card.
18. Passe o mouse sobre um card do lado e clique na máscara dele: o Teatro abre com aquele card.
19. No Teatro, clique numa resposta e aperte Esc durante o "Enviando… Desfazer": nada é enviado e você continua no Teatro. Um segundo Esc volta ao Foco.
20. Aperte 6 no Radar: a lente Teatro abre com o card que precisa de você.
21. Na janela flutuante do Radar, clique no ícone de teatro: o Teatro abre em outra janela, como antes.
22. Repita com o texto em 1,44× e com a janela do Veto estreita: a barra do Teatro fica em duas linhas e nada sai da janela.

## Build 537 · 15/12/2026 15:46

### O que mudou

- No Radar, a barra dos modos (Lista, Colunas, Foco, Histórico e Caminhos) agora fica numa faixa própria acima da lista. Quando você rola, os cartões passam por baixo da borda da faixa e somem com um esmaecido suave; nenhum número, linha "Claude · há 25s · nova" ou barra de desfazer aparece mais por trás dos botões.
- A coluna de ferramentas da esquerda cabe em janelas pequenas. Primeiro os ícones ficam mais próximos uns dos outros. Se ainda faltar altura (por exemplo 1024×700 com texto 1,44 no Foco), as ferramentas se dividem em duas colunas visíveis: à esquerda as de escolher o que aparece (fontes, só decisões, histórico, avisos de filtro), à direita as de agir (ouvir, arquivar, arquivadas, silêncio, janela flutuante, personalizar). Nenhum ícone vai para um menu "…" e todos continuam com o nome ao passar o mouse.
- No Foco, o nome da seção e o passador ("Precisa de você" e "‹ 1 de 3 ›") voltaram a ficar na mesma linha dos modos do Radar (Lista, colunas, Foco, histórico, caminhos), como no Mock D.
- Essa linha fica parada no topo. Só os cartões e a faixa "Vale saber" rolam, por baixo dela; nenhum cartão passa por baixo dos modos.
- O cartão da frente ganhou cerca de 50 pontos de altura, porque o título não ocupa mais uma segunda linha.
- Em janela estreita, o passador desce para baixo do nome, e os modos nunca cobrem o nome nem o passador.
- A Lista e as Novidades continuam iguais.

### Como testar

1. Abra o Radar na Lista, deixe a janela em 1024×700 e o texto em 1,44 (Ajustes → Aparência).
2. Role a lista para baixo: confira que nada do primeiro cartão aparece por trás da barra Lista/Colunas/Foco no canto de cima.
3. Abra o Radar na janela principal e escolha Foco.
4. Confira que "Precisa de você" e "‹ 1 de 3 ›" estão à esquerda, na mesma altura dos modos, à direita.
5. Role os cartões para baixo: o nome, o passador e os modos não se mexem, e o topo dos cartões some com um esmaecido logo abaixo dessa linha.
6. Clique em ‹ e › (ou use ← →) para passar os itens; o número muda e a linha continua no lugar.
7. Aumente o texto para 1,44× (Ajustes → Aparência) com a janela em 1024×700 e repita os passos 4 e 5.
8. Estreite a janela: o passador desce para baixo do nome e os modos não ficam por cima de nada.
9. Ainda no Foco, ligue "Mostrar só decisões" e o silêncio dos avisos: todos os ícones da coluna da esquerda aparecem inteiros, em duas colunas, até o ícone de Personalizar.
10. Aumente a janela: a coluna volta a ser uma só, com o espaço normal entre os ícones.

## Build 526 · 15/12/2026 14:56

### O que mudou

- Quando você responde um cartão, a faixa "Enviando…" ficou discreta: "Desfazer" virou um botão só de texto, sem o vermelho forte, e o tempo restante aparece como uma linha fina que se enche. As linhas finas que apareciam nas duas pontas da faixa sumiram. Vale para a Lista, o Foco e o Teatro.
- Na Lista e no Foco, a lista agora some suavemente na borda de baixo, logo acima do campo de escrever, em vez de cortar uma linha de texto no meio. Depois que você rola, a borda de cima também some suavemente.
- Os cartões de pergunta da Lista perderam a faixa mais clara no topo; o vidro agora é uniforme, como no modelo.
- Um relatório que você pediu aparece em "Pedidos por você" tanto na Lista quanto no Foco. No Foco, sem nenhuma pergunta esperando, os pedidos vêm na frente; com perguntas, eles ficam numa fileira própria embaixo, antes de "Vale saber".
- Uma pergunta que espera sua resposta fica sempre em "Precisa de você", mesmo quando foi você que pediu o trabalho.
- A linha "agora · nova" tem o mesmo espaço dos dois lados de cada ponto.

### Como testar

1. Abra o Radar na Lista e clique em "Publicar" (ou outra resposta) de uma pergunta. Confira que aparece "Enviando “…”…", o tempo "envia em 4 s", uma linha fina que se enche e "Desfazer" só em texto, sem pontas riscadas. Clique em "Desfazer" (ou aperte Esc) e confira que nada foi enviado.
2. Repita no Foco, no cartão da frente, e no Teatro, com o botão de enviar das decisões.
3. Deixe a janela pequena (por volta de 1024×700) com texto grande. Na Lista, confira que a última linha visível some suavemente acima do campo de escrever. Role para baixo e confira que o topo também some suavemente; volte ao topo e confira que o título da primeira seção aparece inteiro.
4. Olhe um cartão de pergunta da Lista de perto: o fundo deve ser uniforme, sem faixa clara no topo.
5. Peça a um agente um relatório no Radar (pedido seu). Confira que ele aparece em "Pedidos por você" na Lista e também no Foco.

## Build 520 · 15/12/2026 14:13

### O que mudou

- Radar, modo Foco: o topo agora é uma linha só, como no desenho escolhido. À esquerda fica o nome da seção ("Precisa de você", ou "Vale saber" quando só há novidades), depois "1 de 3" com as setas, e os modos do Radar na mesma altura. Saiu a frase "Um item por vez · ← → para passar, Return para abrir"; as teclas aparecem ao passar o mouse sobre o nome e sobre "1 de 3".
- Radar, modo Foco: em janela pequena ou com letra grande, os botões de modo não ficam mais em cima do canto do cartão da frente.
- Radar, modo Foco: os cartões dos lados somem suavemente por baixo do cartão da frente. Antes, a borda deles aparecia através do vidro do cartão da frente, como um segundo quadro.
- Radar, modo Foco: uma resposta que está esperando os 4 segundos para ser enviada aparece num cartão do lado como uma linha só, "Enviando “Apagar”…". Antes, a barra inteira com "Desfazer" ficava espremida em três linhas num cartão onde não dá para clicar. "Desfazer" continua no cartão da frente.

### Como testar

1. Abra o Radar com pelo menos três perguntas e aperte 3 (Foco). O topo é uma linha: "Precisa de você", "1 de 3" com setas e os modos do Radar, todos na mesma altura. Passe o mouse sobre "Precisa de você": aparecem as teclas.
2. Deixe a janela com uns 1000 × 700 pontos e a letra em 144%: os modos do Radar ficam na linha do título, longe do cartão da frente.
3. Olhe o lado direito do cartão da frente: não aparece mais nenhum quadro por trás do vidro.
4. Clique numa resposta de uma pergunta e, antes de 4 segundos, aperte ← ou → para ela ir para o lado: o cartão do lado mostra só "Enviando …" numa linha. Volte com a outra seta e o "Desfazer" está no cartão da frente.

## Build 515 · 15/12/2026 13:47

### O que mudou

- Estúdio: os dois botões de comparar, ao lado das versões, agora têm desenhos diferentes. "Antes e depois" é um quadro só, com metade preenchida e uma divisória com uma bolinha no meio. "Lado a lado" são dois quadros separados, cada um com uma montanha pequena. Os nomes ao passar o mouse continuam os mesmos.
- Estúdio: o modo de comparar que está na tela fica aceso, com fundo e borda violeta, e o outro fica apagado.
- Estúdio: com "Lado a lado" ligado, um clique em "Antes e depois" agora troca de modo. Antes, o clique não mudava nada na tela.
- Estúdio: uma miniatura nunca aparece mais como um quadrado vazio. Enquanto a imagem carrega, ela mostra um quadro claro com um brilho suave que passa de um lado para o outro; quando a imagem chega, ela aparece com um esmaecer. Vale para as versões embaixo da imagem, para a Biblioteca, para a faixa fina da Biblioteca e para a Biblioteca que abre por cima da imagem em janela estreita.
- Com "Reduzir movimento" ligado (Ajustes do Mac → Acessibilidade → Tela), o brilho fica parado no meio do quadro.
- Uma imagem que não pode ser lida mostra o quadro claro com um desenho de foto, em vez de um quadrado escuro para sempre.

### Como testar

1. Abra o Estúdio com uma imagem que já tenha uma edição (v1). Ao lado das versões, compare os dois botões sem passar o mouse: um é um quadro com divisória e bolinha, o outro são dois quadros.
2. Clique em "Antes e depois": ele fica aceso em violeta e a imagem mostra a divisória. Clique em "Lado a lado": ele acende, o outro apaga e a imagem mostra os dois quadros. Clique de novo em "Antes e depois": volta a divisória. Clique nele outra vez: a comparação fecha e os dois ficam apagados.
3. Feche e abra o MiniBox e abra o Estúdio. Nas versões e na Biblioteca, cada miniatura aparece primeiro como um quadro claro com brilho e logo vira a imagem. Nenhuma fica como um quadrado escuro vazio.
4. Deixe a janela estreita (menos de 900 pontos de largura), abra a Biblioteca pela faixa fina e veja o mesmo nas miniaturas que aparecem por cima da imagem.
5. Ligue "Reduzir movimento" e abra o Estúdio de novo: o brilho das miniaturas que carregam fica parado.

## Build 512 · 15/12/2026 13:24

### O que mudou

- Chat, visualizador em tela cheia: todo visual (imagem, gráfico, diagrama, página, SVG) tem na barra de cima o botão "Perguntar sobre isto". Ele manda uma pergunta sobre aquele visual para a mesma conversa, fecha o visualizador e deixa o cursor no campo do Chat, pronto para você escrever mais. Antes, num diagrama aberto em tela cheia, perguntar não funcionava.
- No diagrama em tela cheia, "Explicar este ponto" (ao percorrer os passos) também pergunta na conversa, como já fazia dentro do Chat. Ele agora é um botão só com palavras.
- Diagrama em tela cheia: botão "Ver código" ao lado de "Copiar o código". Ele troca o desenho pelo texto do diagrama, em letra de código, que dá para selecionar. Clique de novo para voltar ao desenho. Passar para outro visual com ← → volta sempre ao desenho.
- Página e SVG em tela cheia: o zoom mostrado é sempre o zoom da página. Pinça, ⌘+, ⌘−, ⌘0 e os botões − % + mexem no mesmo número, em qualquer ordem. Antes os dois podiam se afastar: depois de uma pinça até 149,5%, o ⌘+ ia para 199% em vez de 150%.

### Como testar

1. No Chat, peça "desenhe um fluxograma da minha manhã". Passe o mouse no diagrama e clique no botão de expandir. Na barra de cima, passe o mouse nos ícones novos e leia "Ver código" e "Perguntar sobre isto".
2. Clique "Ver código": aparece o texto do diagrama. Selecione uma linha com o mouse e copie. Clique de novo: o desenho volta.
3. Clique "Perguntar sobre isto": o visualizador fecha, a pergunta aparece na conversa, a resposta chega e o cursor já está no campo do Chat.
4. Peça "monte um SVG de um mapa simples" e abra em tela cheia. Faça pinça para aumentar um pouco, aperte ⌘+, faça pinça para diminuir, aperte ⌘−, clique no + da barra. Depois de cada passo, o número da barra bate com o tamanho que você vê. ⌘0 volta a 100%.

## Build 508 · 15/12/2026 12:54

### O que mudou

- Teatro: em janela baixa ou com texto grande (1,44×), nada fica mais escondido embaixo do palco. Quando a pergunta e os dois cartões de baixo não cabem, os cartões "Sua IA cortou" e "A seguir" viram uma linha só, presa embaixo do palco: "Sua IA cortou 2 de 5 trechos · Ver tudo" e o botão "A seguir: O que aconteceu?". A pergunta rola acima dela, com uma borda suave que mostra que tem mais. A sugestão "Perguntar ao agente" continua no palco, logo abaixo da pergunta.
- Teatro: em janela baixa, as cinco perguntas no alto ficam numa linha só (número e nome lado a lado). O nome inteiro aparece ao passar o mouse.
- Teatro: em tela grande (1440 × 900) com texto normal, o palco fica igual a antes.
- Teatro: enquanto o "Precisa de você" tem decisões sem resposta, o canto de baixo mostra só "Arquivar". O "OK, li" volta quando as decisões forem respondidas. Return só vale OK quando o botão aparece.
- Teatro: "OK, li" agora passa ao próximo item, como o Arquivar, mas sem arquivar: o item fica no Radar, marcado como lido. No último item da lista o Teatro fica nele e mostra "OK · marcado como lido".
- Teatro: ⌘Z depois do OK desfaz: o item volta a não lido (se estava assim) e volta ao palco. ⌘Z depois do Arquivar continua trazendo o item de volta.

### Como testar

1. Abra no Teatro (⌘⇧T) um relatório e deixe a janela em 1024 × 700, com texto em 1,44× (Ajustes). Os cartões de baixo viram uma linha só embaixo do palco. Clique "Ver tudo": abre o "Tudo". Volte e clique "A seguir": vai para a pergunta 2. Role a pergunta com o trackpad: tudo aparece.
2. Na mesma janela, veja as cinco perguntas no alto numa linha; passe o mouse num nome cortado e leia o nome inteiro.
3. Abra um relatório cuja IA encontrou decisões ("Precisa de você · 2" embaixo): no canto só há "Arquivar". Aperte Return: nada acontece. Responda e envie: o "OK, li" volta.
4. Abra um relatório sem decisões que não seja o último da lista e clique "OK, li" (ou Return): o Teatro passa ao próximo item. Volte com ↑: o relatório está lá, lido.
5. Logo depois de um OK, aperte ⌘Z: o relatório volta ao palco e fica não lido de novo.
6. Vá ao último item da lista e clique "OK, li": o Teatro fica nele e mostra "OK · marcado como lido".

## Build 502 · 15/12/2026 12:27

### O que mudou

- Teatro: responder agora mostra o que aconteceu. O clique numa resposta vira "Enviando … · envia em 4 s · Desfazer" no lugar do botão, igual ao Radar; Esc ou Desfazer cancela sem enviar nada. Depois aparece o recibo (enviado, entregue, a resposta do agente).
- Teatro: num card que pede decisão, os botões do próprio card (por exemplo "Publicar" e "Adiar") ficam visíveis embaixo. Antes eles sumiam atrás da linha "Escreva para sua IA…".
- Teatro: um relatório tem "OK, li" e "Arquivar" no canto de baixo. Return é OK; E ou ⌫ arquiva e passa para o próximo item; ⌘Z traz de volta.
- Teatro: "Itens do Radar". Na barra de cima, uma bolinha por item do Radar, com a cor do estado (precisa de resposta, enviando, respondido, relatório) e "3 de 6". O ícone de lista ao lado de "10 s" troca a coluna da esquerda: em vez do ROTEIRO, a lista completa, "Precisa de você" primeiro e "Vale saber" depois. Clique num item ou use ↑ ↓ para trocar de item sem fechar o Teatro. O Teatro lembra a escolha.
- Teatro: acabou o botão "Instalar" (ou outro nome inventado pela IA) no cartão "Sua IA cortou". Num relatório que não pede nada, o cartão sugere uma linha só: Perguntar ao agente: "Como eu testo isso?", escrita como você perguntaria ao agente. Um clique manda só essa pergunta, sem nome de botão na frente, com os 4 segundos para desfazer, e a sugestão some depois de enviada. O ✕ ao lado ("Esconder sugestão") tira a linha. Quando o card pede uma resposta, a sugestão não aparece.
- Teatro: um relatório sem decisão não diz mais "Os botões ficam fixos embaixo até você responder.".

### Como testar

1. Abra no Teatro (⌘⇧T) um relatório que tem perguntas, escolha uma opção no "Precisa de você" e clique "Enviar": aparece "Enviando … Desfazer" por 4 s. Aperte Esc: nada vai. Repita e espere: aparece "Enviado".
2. Abra no Teatro um card com botões (ex.: Publicar / Adiar): os botões estão embaixo; clique num e veja o Desfazer.
3. Abra um relatório sem pergunta no Teatro: aperte Return e veja "OK · marcado como lido". Aperte E: o Teatro passa ao próximo item; ⌘Z traz o relatório de volta.
4. No Teatro, aperte ↓ e ↑: o item troca sem fechar a janela. Clique no ícone de lista ao lado de "10 s": a coluna mostra "Itens do Radar". Feche e abra o Teatro de novo: a lista continua aberta.
5. Abra no Teatro um relatório que não pede nada: no cartão "Sua IA cortou" há uma linha "Perguntar ao agente: …" e um ✕, sem "Instalar" e sem "Não precisa". Clique na linha: aparece o Desfazer de 4 s; espere e veja que o agente recebeu só a pergunta. Clique no ✕ num outro relatório: a linha some.

## Build 496 · 15/12/2026 11:55

### O que mudou

- Chat em janela estreita com texto grande: nada mais fica cortado na direita. A sua pergunta, a imagem com o botão de expandir e a caixa de mensagem cabem na coluna.
- A caixa de mensagem passa os ícones que não cabem para uma segunda linha, em vez de empurrar a janela.
- A barra da página (Preview, Código, zoom) também quebra em duas linhas, e o botão de expandir fica sempre à vista, no canto.
- O nome do modelo ganha a própria linha em vez de virar "R…o".

### Como testar

1. Em Ajustes, deixe o texto maior. Abra o Chat e estreite a janela até perto do mínimo.
2. Mande uma imagem e pergunte algo sobre ela: a pergunta, a imagem e o botão de expandir cabem, sem nada cortado na direita.
3. Peça "monte uma página com um gráfico": a barra da página quebra em duas linhas e o botão de expandir continua no canto.
4. Olhe a caixa de mensagem: todos os ícones aparecem, em uma ou duas linhas.

## Build 491 · 15/12/2026 11:48

### O que mudou

- Decisão de verdade: quando um card pede resposta, cada opção do card Decisão ganha um botão "Escolher". Clicar envia a resposta com os 4 segundos para desfazer, igual aos outros botões.
- Se as opções do texto não batem com as respostas do card, os botões do card aparecem logo embaixo, em "O card pede uma resposta".
- Relatório que só compara opções agora diz "Opções no relatório · só leitura · não pede resposta", e nada nele parece botão.
- Os botões de vista do card (Placar, Decisão, Passos, Frases) ficaram só com texto e cantos retos, sem a pílula redonda com ícone.
- "Arquivar tudo que não espera resposta" não leva mais os cards fixados. Antes ele arquivava cards fixados e ainda não lidos, e eles pareciam sumir.
- Cada card arquivado agora registra quem arquivou e por qual botão, na linha do tempo do card.

### Como testar

1. Abra "Exemplo Decisão: Hostinger ou Vercel" no Radar: o card diz "Opções no relatório" e "só leitura", sem botão.
2. Abra um card que pede uma decisão entre opções e clique em "Decisão": cada opção tem "Escolher"; clique numa e veja o Desfazer de 4 segundos.
3. Aperte Desfazer: o card fica e nada é enviado.
4. Fixe um card, depois use "Arquivar tudo que não espera resposta": o card fixado continua no Radar.

## Build 483 · 15/12/2026 11:08

### O que mudou

- Radar no modo Foco: um relatório novo só aparece depois que a IA privada termina de ler. Antes ele aparecia e sumia um segundo depois, quando a IA o julgava ruído. Perguntas com botões continuam aparecendo na hora.
- Chat: cada visual (gráfico, diagrama, página, SVG, imagem) tem um único botão "Expandir", no canto. Ele abre o mesmo visualizador em tela cheia do Radar, com zoom.
- No visualizador do Chat: zoom com − % +, ⌘+ / ⌘− / ⌘0, arrastar a imagem, e as setas ← → passam para o próximo visual da conversa. Esc fecha o visualizador antes de qualquer outra coisa.
- No Chat estreito, o botão de expandir da página não some mais da barra. Um clique duplo no visual também abre em tela cheia.
- Respostas longas: o botão que antes também se chamava "Expandir" agora se chama "Ler em página grande".
- Ajustes → Agentes: nova opção "Acordar só em algumas pastas". Você escolhe uma pasta e só as conversas do Claude Code abertas nela acordam com a sua resposta. Vem desligada; nada foi ligado neste Mac.

### Como testar

1. Deixe o Radar no Foco e peça a um agente um relatório. Ele aparece uma vez e fica, ou não aparece se a IA achar que é ruído. Não pisca mais.
2. No Chat, peça "monte uma página com um gráfico". Passe o mouse no canto do visual e clique no botão de expandir.
3. No visualizador, use ⌘+ e ⌘−, depois aperte Esc: ele fecha e o Chat volta como estava.
4. Com dois visuais na mesma conversa, abra um e use as setas ← → para trocar.
5. Estreite a janela do Chat: o botão de expandir continua visível.
6. Abra Ajustes → Agentes. Em "Neste Mac" aparece "Acordar só em algumas pastas", com "Nenhuma pasta". Só confira; não precisa ligar.

## Build 473 · 15/12/2026 10:56

### O que mudou

- Novidades agora mostra cada build instalado neste Mac: o que mudou e como testar, o mais novo em cima.
- A partir deste build, toda instalação registra a sua entrada sozinha e manda o resumo no Radar.
- Os cards animados (Placar, Decisão, Passos) agora aparecem logo ao abrir um relatório, em cima do Resumo. Antes só apareciam no fim do Original.
- "Nenhum erro" e "sem falhas" aparecem como notícia boa, não como alerta vermelho.

### Como testar

1. Abra o menu do Veto e clique em Novidades.
2. Em "Builds neste Mac", o build de cima tem a marca "instalado".
3. Leia "Como testar" desse build e siga os passos.
4. No Radar, abra "Teste dos cards: Placar, Decisão e Passos": o anel 38 de 40 aparece em cima, sem clicar em nada.
5. Clique em Decisão e em Passos, nos botões logo acima do card.

## Build 469 · 15/12/2026 09:46

### O que mudou

- Radar: as teclas 1 a 5 trocam a vista (Lista, Colunas, Foco, Novidades, Caminhos) também na janela principal.
- Esc fecha uma coisa por vez: primeiro o visual ampliado, depois cancela a escolha que você acabou de clicar, depois volta.
- Depois de clicar numa resposta, você tem 4 segundos para desfazer. Nada é enviado nesse tempo.
- Visual de um card abre grande, com zoom, e ocupa a largura toda do card.
- Estúdio: o painel da direita perdeu os botões redondos com ícone e texto. Abas só com texto, botões em 2 colunas.
- iPhone: botões só com texto, folha "Comentar", e cards vencidos ou sem opções podem ser arquivados.

### Como testar

1. Abra o Radar na janela principal e aperte 1, 2, 3, 4 e 5: a vista muda a cada tecla.
2. Abra um card com visual e clique no visual: ele abre grande. Aperte Esc: só o visual fecha.
3. Clique numa resposta de um card e logo em seguida aperte Esc ou clique em Desfazer: o card fica e nada é enviado.
4. Abra o Estúdio e veja o painel da direita: nenhum botão redondo com ícone e texto juntos.

## Build 452 · 15/12/2026 08:23

### O que mudou

- Cards animados no Radar, sem custo: Placar (anel com a nota, como "38 de 40"), Decisão (opções lado a lado com a recomendada marcada) e Passos (linha ligando as etapas).
- Cada item desses cards vem de uma frase do relatório. Clicar no item mostra a frase.
- Ajustes → Agentes: um interruptor para o Veto acordar a IA quando você responde. Vem desligado.
- Cada sessão de IA ganhou um botão de reiniciar, que pede confirmação antes.
- Radar: as vistas foram para um seletor no canto de cima à direita. A vista Filtro saiu; os filtrados ficam no fim da Lista.

### Como testar

1. No Radar, abra o relatório "Teste dos cards: Placar, Decisão e Passos".
2. Veja o anel encher até 38 de 40. Clique em Decisão e depois em Passos.
3. Clique num item de qualquer card: a frase de onde ele saiu aparece.
4. Abra Ajustes → Agentes e procure o interruptor de acordar a IA e o botão de reiniciar sessão.
