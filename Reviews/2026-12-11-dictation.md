# Revisão de ditado e recuperação de texto

Base local `f80a32c` · macOS e iOS/iPadOS · 11 de dezembro de 2026

A revisão estática percorreu os módulos Swift dos dois apps, do núcleo e das extensões. A leitura se concentrou nas transições entre captura, reconhecimento, armazenamento e inserção. Os testes usam dados sintéticos. A revisão não cobre cada linha nem substitui uma sessão de ditado em aparelho.

## Evidências e mudanças

| Fluxo | Falha observada | Como verificar |
| --- | --- | --- |
| Teclado em modo Warm | A reinicialização podia apagar o resultado entre duas consultas. | `warmRestartPreservesResultWithoutExtendingDelivery` simula as duas atualizações e confere a expiração original. |
| Histórico | Ao ultrapassar o limite, uma gravação malsucedida podia remover arquivos da entrada anterior. O app e o teclado também podiam sobrescrever alterações um do outro. | `failedSaveKeepsPreviousMedia` força falha de escrita. `appAndKeyboardShareHistoryAcrossConcurrentWritesAndStaleSync` usa dois atores no mesmo diretório e uma sincronização desatualizada. Falta repetir com dois processos reais. |
| Correção | O teclado podia transformar o final de um link em palavra acentuada. | `autocorrectionProtectsOnlyTheCurrentURL` cobre a mesma palavra dentro e fora do link. |
| Recuperação | O app descartava o áudio após uma falha na importação ou na recuperação do registro temporário. | Forçar falha de transcrição com áudio sintético, reabrir o app e verificar se o arquivo permanece até o primeiro salvamento bem-sucedido. Teste manual pendente. |
| Cancelamento no Mac | Uma drenagem cancelada podia encerrar a próxima gravação. | `cancelledTailDrainLeavesNextBufferAlone` confirma que a tarefa cancelada preserva o novo áudio. |
| Preferências e sincronização | O envio global ignorava a opção desligada por app. Regras excluídas podiam voltar. | `explicitOffSuppressesGlobalReturn` e `deletedRulesStayDeletedAfterSettingsRoundTrip`. A segunda prova usa uma cópia antiga em memória. CloudKit real continua pendente. |

## Riscos que permanecem

- **Gravações longas.** Em `AudioCaptureEngine.appendConverted`, o limite de 30 minutos interrompe o armazenamento de amostras e mantém o cálculo do pico. Testar com limite reduzido e um marcador sonoro além do corte. A interface precisa informar a interrupção ou encerrar a captura.
- **Companion sem resposta.** Em `CompanionClient.sendHTTP`, o prazo de conexão termina quando o transporte fica pronto. Testar um destino local de desenvolvimento que aceita a conexão e fica em silêncio. Confirmar que o cancelamento encerra a espera e que a preferência de processamento local é respeitada.
- **Envio automático.** No caminho da área de transferência em `TextInjector`, a leitura e a confirmação do aplicativo em foco podem disparar Return antes da verificação do texto no campo. O teste deve distinguir leitura da área de transferência e inserção confirmada. Manter o envio automático desligado durante testes de recuperação.

## Validação manual pendente

1. Em um documento de teste no Mac, tocar duas vezes na tecla de ditado e depois parar. Ativar ⌃⌘V e confirmar uma única inserção, sem envio. Repetir com o atalho ocupado.
2. Em iPhone e iPad, testar a barra com Acesso Total ligado e desligado, em retrato e paisagem, com VoiceOver. Selecionar um ditado recente, mover o cursor e tocar em Desfazer. Nenhum texto anterior deve ser apagado.
3. Voltar da gravação no app para outro campo. Confirmar que nada entra sem tocar em Colar. Ocultar e reabrir o teclado enquanto o modo Warm transcreve e verificar se as teclas reaparecem.
4. Desligar o modo Warm durante a gravação pelo teclado. Conferir o indicador de microfone, a Atividade ao Vivo e a próxima gravação.

## Referências e limites

- [Hex](https://github.com/anomalyco/hex) e [Suniye](https://github.com/kishanhitk/suniye) motivaram o atalho de recuperação. A implementação reutiliza o caminho de colagem manual do Sussurro.
- [FluidVoice](https://github.com/altic-dev/FluidVoice) separa reconhecimento e revisão local. No Sussurro, a revisão que devolve texto idêntico agora evita uma segunda aplicação do dicionário no Mac.
- [MacStories, edição 541](https://www.macstories.net/club/macstories-weekly-issue-541/building-the-perfect-keyboard-and-dictation-for-me-part-2-well-i-guess-im-training-models-now/) ofereceu apenas a introdução pública. As imagens fornecidas mostram a barra de sugestões, cartões de conteúdo e prévia em dois tons. O menu implementado exibe cinco transcrições locais sob demanda. Não há coleta contínua da área de transferência, treinamento de modelo ou nova inferência ao vivo na extensão.
