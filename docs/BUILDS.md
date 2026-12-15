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
