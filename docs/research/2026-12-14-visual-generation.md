# Texto do agente → visual que explica de relance

Pesquisa de 14/12/2026 para o Veto (Radar). Pergunta do Tiago: "tem como termos um modelo local que rode, ou um barato, para gerar animações, imagens etc. sobre o texto que recebemos?"

Página visual com todos os resultados: [`2026-12-14-visual-generation.html`](2026-12-14-visual-generation.html).
Anexos completos: [modelos locais](2026-12-14-visual-generation-local-models.md) (pesquisa do worker Neon) e [preços na nuvem](2026-12-14-visual-generation-cloud-pricing.md) (pesquisa do worker Astra). Código dos testes: [`assets/2026-12-14-visual-gen/code/`](assets/2026-12-14-visual-gen/code/).

Todos os testes usaram 3 textos inventados (`samples.json`): um status de deploy, uma decisão SQLite × Postgres e um fluxo de 5 passos. Nada do Radar real foi lido nem enviado.

## Máquina

- Este Mac: Apple M4 Pro, 14 núcleos, 48 GB, 30–34 GB livres em disco, swap 21 GB em uso, carga 100–140 durante os testes (pico de 405).
- M5 Max (`tyago`, tailnet `100.65.101.108`): servidor Splash na porta 8001 com `SC117/Qwen3.8-Flash-Next-GSQ-RCO-abliterated-GGUF:IQ3_S`.
- Servidor local Splash `127.0.0.1:8000` com `OpenUncensored/Qwen4-35B-A3B-Uncensored-GGUF:Q4_K_M` (o mesmo que o MiniBox usa).

## Resultados medidos

| Rota | Onde | Tempo | Acerto | Defeitos |
|---|---|---|---|---|
| LLM → JSON (6 campos) → card SwiftUI animado | Qwen4 local | 3,9 / 5,0 / 7,4 s | 3/3 JSON válidos | Inventou o passo "Ativar no próximo relatório"; omitiu a vantagem do Postgres |
| Idem | Qwen3.8-Flash no M5 | 3,2 / 5,2 / 7,9 s | 3/3 | nenhum fato inventado |
| Idem, com Apple Foundation Models (`@Generable`) | no aparelho, macOS 27 | 2,8 / 3,2 / 9,8 s | 1/3 layout certo | decisão classificada como `status`; fluxo sem passos |
| LLM escreve SVG animado livre | Qwen4 local | 10,8–15,3 s | 3/3 com SVG; 1/3 limpo | texto cortado, passo 3 sumiu |
| Idem | M5 | 25–33 s | 2/3 com SVG; 1/2 limpo | barras fora da caixa; 1 caso estourou 3.500 tokens |
| Render dos cards SwiftUI para 120 quadros PNG | `ImageRenderer` | 5,0–7,6 s por card | — | só para exportar; no app a animação é ao vivo |
| Z-Image-Turbo 6B 4-bit (mflux 0.24), 1024×576, 9 passos | este Mac | 113 / 136 / 241 s | visual bom | "SQite"; "/" coberta no 38/40; passo 5 errado |
| Z-Image, ilustração sem texto 1440×832 | este Mac | 329 s, pico 9,1 GB | limpa | — |
| Híbrido: ilustração + card SwiftUI | este Mac | imagem em fila + card instantâneo | números 100% certos | rodapé encosta na borda (ajuste de layout) |
| FastMetal-5B, vídeo 5 s 832×448, melhor de 3 sementes + texto SwiftUI por cima | este Mac | 108 / 191 / 273 s; pico 7,0 GiB | juiz local 9/10 (semente 7); Seedance pago 7/10 | refino 2× piorou o anel (7/10); qualidade varia por semente |

Os tempos do Z-Image incluem carregar o modelo a cada imagem, com a máquina sobrecarregada. Publicações dão 50–88 s num M4 Pro com o modelo já carregado (ver anexo de modelos locais). Pico de RAM medido: 7,6–9,1 GB.

## Conclusões

1. **Texto e números nunca vêm de um modelo de imagem.** Z-Image é o melhor modelo local para texto, e mesmo assim errou 2 de 3 imagens com texto.
2. **A IA local deve preencher um roteiro pequeno, não desenhar.** O JSON de 6 campos deu 9/9 válidos em 3–8 s. O SVG livre ficou mais rico, mas com defeitos em 3 de 5. O resultado bate com a pesquisa citada pelo Neon ("Shorter Is Not Cheaper", out/2026): DSL pequena e fechada funciona; DSL aberta falha em modelos de 7–30B.
3. **A IA da Apple ainda não serve para escolher o layout.** Ela é a integração mais simples (dentro do app, sem servidor), mas acertou 1 de 3.
4. **Precisa de checagem.** Todo número e nome do card tem que aparecer no texto de origem; o passo inventado teria sido barrado.
5. **Ilustração e vídeo são opcionais e lentos no Mac.** Devem rodar em fila, antes de o card abrir, atrás de flag, e pausar quando a carga sobe.

## Custo por 100 cards

| Opção | 100 cards (USD) | Tempo por item | Sai do Mac |
|---|---:|---|---|
| Roteiro local + SwiftUI | 0 | 4–8 s | nada |
| Imagem local Z-Image | 0 | 2–5 min carregado | nada |
| Imagem local FLUX.2 klein 4B (não testado) | 0 | 20–24 s publicado | nada |
| Runware FLUX.2 klein 4B | 0,11 | ~2 s | descrição da cena |
| Replicate/Pruna P-Image-Ideogram | 0,30 | ~4 s | descrição |
| Higgsfield Soul 2 1080p | 0,57 | — | descrição; treinam se não desligar |
| Ideogram Medium | 1,00 | 3–5 s | descrição + texto curto |
| OpenAI GPT Image baixo | ~2,47 | até 2 min | descrição |
| Recraft vetor | 5–8 | ~3 s | descrição |
| Vídeo Replicate Wan 2.2 5B, 5 s | 1,25 (480p) / 2,50 (720p) | ~13 s | descrição |
| Vídeo Pruna P-Video rascunho | 2,50 | ~1 min | descrição |
| Vídeo Seedance 1.0 Pro Fast | ~5 | ~47 s | descrição |
| Vídeo Higgsfield Wan 3.0 480p | 18,75 | ~3 min | descrição |
| Vídeo Veo 3.1 Lite 720p | 30 | ~76 s | descrição |
| Vídeo local FastMetal-5B | 0 | ~2–4,5 min por clipe | nada |

Fontes, datas e notas de privacidade de cada linha: [anexo de preços](2026-12-14-visual-generation-cloud-pricing.md).

## Recomendação

| Flag | O que faz | Padrão |
|---|---|---|
| `visual.cards` | `MiniBoxAIRunner` → JSON → 5 moldes SwiftUI (status, decisão, fluxo, gráfico, linha do tempo) + checagem de números | ligada |
| `visual.illustration` | fila em segundo plano gera 1 ilustração sem texto por card (local primeiro; nuvem só com permissão, enviando só a descrição da cena) | desligada |
| `visual.video` | clipe de 5 s local (FastMetal), melhor de 3 sementes, texto nativo por cima | desligada; **decisão do Tiago, 14/12: o caminho principal é a animação SwiftUI** ("acho que o plano de fazer uma animação com o SwiftUI vai dar melhor"; "já tá indo para um caminho bom, tem que melhorar somente") |

## Higgsfield: plano de teste (não executado)

- Higgsfield não é o mais barato: Soul 2 custa US$ 0,57/100 imagens, contra US$ 0,11 no Runware. O valor dele é agregar Kling, Seedance, Wan 3.0 e Soul numa API só.
- A API é pré-paga (mínimo US$ 5) e separada dos créditos do site. Os termos permitem treino nos dados até você desligar (efeito em até 10 dias úteis).
- Teste proposto, com 5 textos inventados: 3 imagens Soul 2 + 2 clipes de 5 s (Seedance e Kling). Custo estimado abaixo de US$ 2.
- Precisa: Tiago criar a chave de API e colocar no cofre do MiniBox. Nada foi feito sem ele.

## Próximos passos

1. Feito em 14/12: FastMetal-5B testado (tabela acima). Modo Imagem detalhado em `2026-12-14-visual-studio-spec.md`, protótipo em `2026-12-14-visual-studio-prototype.html`.
2. Testar FLUX.2 klein 4B (4,6 GB) e FastMetal-14B (27 GB sem `ema/`) no M5 Max, que tem mais RAM e disco.
3. Se aprovado: protótipo de `visual.cards` dentro do Veto, com checagem de números.
