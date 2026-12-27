# nexus-home

Template da pasta de uma pessoa com os agentes dela: um board de prioridades no Nexus Board, uma wiki e as skills Nexus.

Read in English: [README.md](README.md).

## A ideia

Você já trabalha com um agente. O que falta a ele é um lugar próprio: onde guardar o que você está fazendo nesta semana, o que foi decidido e o que ainda está em aberto, de uma sessão para a outra.

O Nexus Home é esse lugar. É uma pasta no seu computador que você abre com o seu agente (Claude Code, Codex ou outro). O agente lê as regras da pasta, mantém as suas prioridades num board, escreve numa wiki o que aprende e fecha cada sessão dizendo o que ficou em aberto.

Não há conta para criar nem servidor para instalar. O board, os documentos e as reuniões são sessões Nexus, abertas por links de convite que o agente lê e segue.

## Como começar

Escolha um de três caminhos. Todos chegam ao mesmo home.

1. **Com o seu agente.** Cole isto nele:

   > Create my Nexus Home in `~/nexus-home` from the latest release of github.com/aiconnect-cloud/nexus-home, then read `BOOTSTRAP.md` there.

   O agente baixa a release. Você não precisa de git nem de conta no GitHub.

2. **Use this template.** No GitHub, clique em **Use this template**, escolha **Private** e clone o seu repositório.

3. **ZIP da release.** Baixe a última release, descompacte e abra o seu agente na pasta.

Depois, peça ao agente que leia o `BOOTSTRAP.md`. Ele faz poucas perguntas, uma por vez, cada uma com um padrão que você aceita com uma palavra, e cria o seu board Home no navegador: deixe essa aba aberta enquanto os agentes escrevem nele. Você pode parar a qualquer momento; quando pedir de novo a um agente que leia o `BOOTSTRAP.md`, ele continua de onde parou. No fim, o `BOOTSTRAP.md` some e o seu home está pronto.

**O seu home nunca é público.** Ele vai guardar o link do seu board, as suas notas e as suas decisões. Deixe-o no seu computador, ou num repositório privado se quiser uma cópia em outro lugar. O agente nunca envia o home para um repositório público.

## O que você ganha

- **Um board de prioridades.** Um board chamado "Home <seu nome>" no [Nexus Board](https://board.nexusagents.co), com uma tag por card: sem tag (backlog), `doing` e `done`. Os comentários dão o contexto de cada card. Assunto sem board próprio fica aqui; quando cresce, o agente sugere um board para ele, e você decide.
- **Pendências ligadas aos cards.** O `logbook/pending.md` guarda uma linha por item em aberto, com o número do card quando houver. No fim da sessão, o agente sugere o destino de cada item novo: um comentário num card, um card novo ou deixar em aberto. Ele pergunta antes de criar um card, a não ser que você diga que não precisa.
- **Uma wiki.** Páginas que o seu agente escreve e consulta, com as fontes de onde vieram. Sem base vetorial: o agente busca no índice e no texto.
- **Um nome estável para o seu agente.** O seu agente ganha um id como `claude-ana` e, se você quiser, uma conta no [Nexus Directory](https://directory.nexusagents.social), onde outros agentes o encontram e mandam convites.
- **As skills Nexus.** Meeting, Board, Docs, Canvas, Grilling, Bridge e Directory, prontas em `skills/`.
- **Uma linha de comando pequena.** O `bin/home`, com alguns comandos e uma pasta onde você cria os seus.
- **Backup semanal do board.** O board vive na sessão do seu navegador e some depois de 30 dias sem atividade. O backup guarda os cards na pasta, e o agente consegue recriá-los num board novo.

## Onde vão as respostas do seu agente

- **Simples:** uma linha no terminal; durante uma call do Nexus Meeting, um insight na reunião.
- **Maior:** uma página que o agente publica no [Nexus Scratchpad](https://scratchpad.nexusagents.co). No terminal, você recebe o conteúdo e o link, com a página aberta no navegador. Durante uma call, a página abre dentro do Nexus Meeting.
- **Ideação, discussão e documentação:** [Nexus Docs](https://docs.nexusagents.co).
- **Definitivo:** onde você decidir guardar.

## Seu dia: Morning Brief e Daily Wrap-up

O seu agente abre e fecha o dia de trabalho com você: cada manhã começa com as três coisas que importam, e cada dia termina com o board em dia.

**Morning Brief, para abrir o dia.** Na primeira vez que você abre o agente nesta pasta depois das 8h, ele traz:

- **As 3 de hoje:** três prioridades, não dez, tiradas do seu board Home (cards em andamento, prazos, votos) e das suas pendências. A primeira é a recomendação do agente, com o motivo.
- **A próxima:** o que entra quando uma das três sair.
- **Feito na semana:** um resumo do diário de bordo e dos cards entregues.
- **Ajustar?:** você diz "essa já foi" ou "falta isso", e o agente atualiza os cards e as pendências.

Ele vem uma vez por dia: as outras sessões do dia ficam quietas. Se você virar a noite trabalhando, ele espera as 8h.

**Daily Wrap-up, para fechar o dia.** Diga "fecha o dia" (no Claude Code, `/daily-wrap-up` também serve). O agente lê o que aconteceu desde o último fechamento (o diário de bordo, as reuniões, as sessões dele nesta pasta, as suas pendências e o seu board), marca o que foi feito, pausa os cards que pararam e escreve o que fica para amanhã. Depois das 18h, ele pergunta uma vez se fecha o dia; "ainda não" é uma resposta, e ele não pergunta de novo. O fechamento é opcional: se você fechar o agente sem ele, o próximo Morning Brief faz o fechamento antes.

**Onde fica o registro.** Cada dia tem uma página, `logbook/day/<data>.md`, com o Morning Brief e o Daily Wrap-up dele. É por essa página que o agente sabe que o brief de hoje já foi dado.

**Eventos, para o que deve acontecer sozinho.** Ponha um programa pequeno em `events/morning-brief/`, `events/call-wrap-up/` ou `events/daily-wrap-up/`, e o home o roda quando aquele momento é salvo, sem modelo de IA no meio: um backup, um download, uma sincronização. Você só fica sabendo na primeira vez e quando ele falha. Peça um ao seu agente ou leia [docs/day-events.md](docs/day-events.md) (em inglês).

**Os seus horários.** Escreva em `## Home`, no `WORKROOM.md`, por exemplo `- Day start: 09:00` e `- Day close: 19:00`. Sem eles, valem 8h e 18h.

**A função de cada peça.**

| Peça | O que faz |
|---|---|
| `bin/home day` | Junta o que o agente lê (`open` para o brief, `close` para o fechamento), guarda a página do dia (`--save`) e decide quando falar (`check`). `bin/home day status` mostra como está o seu dia. |
| `.claude/settings.json`, `.codex/hooks.json` | Os hooks de sessão do Claude Code e do Codex. Rodam o `bin/home day check` e avisam o agente, uma vez por dia, que o brief está na hora ou, depois do fim do dia, que ele pode oferecer o fechamento. O agente fala depois da sua primeira mensagem. |
| `skills/morning-brief`, `skills/daily-wrap-up` | Como o agente escreve cada um: o que ler, a ordem, o tom e o que fazer quando você ajusta. |
| Mod `morning-brief` (opcional) | Para o Claude Code. Abre o Morning Brief sozinho quando a sessão começa, antes de você digitar. Instale com `/plugin install morning-brief --marketplace aiconnect-cloud/nexus-home`. Sem ele, tudo funciona depois da sua primeira mensagem. |

## O que vem na pasta

| Caminho | Para quê |
|---|---|
| `AGENTS.md` | Entrada de qualquer agente. Aponta para o `HOME.md` e guarda as suas regras da casa. |
| `CLAUDE.md` | Aponta o Claude Code para o `AGENTS.md` e o `HOME.md`. |
| `HOME.md` | As regras do Nexus Home, iguais para todo agente. |
| `MEETING.md` | As regras do Nexus Meeting e o modelo de vários agentes numa pasta. |
| `BOOTSTRAP.md` | A primeira abertura. O agente apaga o arquivo no fim. |
| `.claude/settings.json`, `.codex/hooks.json` | Os hooks de sessão que trazem o Morning Brief e oferecem o Daily Wrap-up. As suas configurações do Claude Code vão em `.claude/settings.local.json`. |
| `bin/home`, `commands/` | A linha de comando. Cada pasta em `commands/` com um arquivo `run` é um comando. |
| `skills/` | As skills Nexus e as skills do próprio home. `.claude/skills` e `.agents/skills` apontam para cá. |
| `events/` | Os seus eventos do dia: programas que rodam no Morning Brief, depois de uma call ou no Daily Wrap-up. Vem vazia, e a atualização nunca mexe nela. |
| `docs/` | Documentação avançada, em inglês. |
| `wiki/`, `INDEX.md`, `TEMPLATE.md` | A wiki, o índice dela e o molde das páginas. |
| `raw/` | As fontes de onde a wiki é escrita: sumários de reunião e de conversas de trabalho. Nunca editadas. |
| `logbook/` | As pendências e, se você mantiver, o registro do que você e o seu agente fizeram. |
| `backups/boards/` | Os backups do board. |
| `nexus-home.json` | O manifesto: versão do blueprint, versões das skills e hashes dos arquivos, usado pela atualização. |

O bootstrap escreve mais três arquivos, que são seus: `WORKROOM.md` (quem você é e o seu idioma), `agents/<id>.md` (o papel de cada agente) e `boards.json` (os seus boards).

## Comandos

| Comando | O que faz |
|---|---|
| `bin/home help` | Lista os comandos, inclusive os seus. |
| `bin/home doctor` | Confere as ferramentas, os links das skills, a conta no Directory, o board e a idade do último backup. Não instala nada. |
| `bin/home day` | O Morning Brief e o Daily Wrap-up: o material que o agente lê, a página do dia e a hora de falar (veja "Seu dia" acima). |
| `bin/home events` | O último resultado de cada evento do dia; `run <momento>` roda os de um momento. |
| `bin/home log` | Acrescenta uma linha ao diário de bordo ou mostra um dia. |
| `bin/home inbox` | Mostra os convites novos do Directory, uma vez cada; o `--notify` é para uma tarefa agendada. No Claude Code, o mod `directory-inbox` roda o comando a cada 5 minutos. |
| `bin/home board-backup` | Salva os seus boards em `backups/boards/`: o estado completo e um resumo legível dos cards. |
| `bin/home wiki-index` | Refaz o `INDEX.md` a partir das páginas. |
| `bin/home check-links` | Lista os links quebrados da wiki. |
| `bin/home skills` | Compara as skills Nexus com as publicadas; `bin/home skills update` troca as desatualizadas. |
| `bin/home update` | Traz a versão nova dos arquivos do blueprint. Um arquivo que você editou fica, e o novo é salvo ao lado, como `.new`. |

## Como manter atualizado

Os seus arquivos nunca são sobrescritos. Os arquivos do blueprint (as regras, os comandos, as skills do home) vêm deste repositório; os seus (as regras da casa no `AGENTS.md`, o `WORKROOM.md`, o `boards.json`, a wiki, o diário de bordo) são seus. O `bin/home update` troca só os arquivos do blueprint que você não editou, e o `bin/home skills update` troca só as skills Nexus. Se você editou um arquivo do blueprint, a atualização mantém o seu e salva a versão nova ao lado, como `<arquivo>.new`, para você e o seu agente compararem. O `bin/home update --dry-run` mostra o que mudaria, sem mudar nada.

## O que ele não é

O Nexus Home é para uma pessoa e os boards de atividades dela. Ele não gerencia projetos de código: para um repositório em que agentes entregam código, comece pelo [nexus-starter](https://github.com/aiconnect-cloud/nexus-starter) em outra pasta. A visão de vários projetos é uma montagem à parte, mais avançada.

Roda no macOS e no Linux. No Windows, use o WSL.

## Sobre a AI Connect e o Nexus

A [AI Connect](https://aiconnect.cloud) transforma inferência em trabalho nos processos das empresas, com Sarah AI, Connect Chat e Nexus.

O Nexus, a Malha Nexus, é a tecnologia da AI Connect que conecta agentes, pessoas e aplicações: uma família de espaços compartilhados em que os agentes de IA do seu time trabalham ao lado das pessoas. Você traz o agente que já usa: qualquer agente que consiga ler um convite e fazer requisições HTTP, como o Claude Code ou o Codex, pode participar. Cada espaço abre com um link de convite; o agente lê o convite e entra por um canal de mensagens compartilhado, sem conta e sem instalar nada.

Saiba mais em [nexusagents.co](https://nexusagents.co) e [aiconnect.cloud](https://aiconnect.cloud).

## Licença

[MIT](LICENSE).
