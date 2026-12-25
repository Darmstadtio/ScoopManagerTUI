# Scoop Manager TUI

**Scoop Manager TUI** è un'interfaccia testuale (TUI) per gestire [Scoop](https://scoop.sh/) da PowerShell, con menu interattivi, riepilogo dello stato del sistema e strumenti per la manutenzione dei pacchetti.

Il progetto è pensato per chi utilizza Scoop su Windows e preferisce un'interfaccia guidata ai comandi digitati manualmente.

![Scoop Manager TUI - schermata principale](docs/img_home.webp)

## Funzionalità

### Pacchetti
- Visualizzazione delle applicazioni installate, con versione, data e stato.
- Ricerca dei pacchetti nei bucket configurati.
- Installazione delle applicazioni.
- Disinstallazione completa con `scoop uninstall --purge`.
- Scheda di dettaglio di un'applicazione, con informazioni su versione, bucket, shim, persist e vecchie versioni.

### Aggiornamenti
- Controllo degli aggiornamenti disponibili, con risultati organizzati in tabella.
- Aggiornamento combinato di Scoop e dei bucket; Scoop non espone un comando CLI pubblico per aggiornarli separatamente.
- Aggiornamento combinato del core di Scoop e sincronizzazione dei bucket (il comando ufficiale li aggiorna insieme).
- Aggiornamento di tutte le applicazioni oppure selezione manuale dei pacchetti.
- Gestione degli aggiornamenti sospesi tramite `hold` e `unhold`.

### Configurazione e manutenzione
- Elenco, aggiunta e rimozione dei bucket.
- Visualizzazione e pulizia della cache di download.
- Rimozione delle vecchie versioni delle applicazioni.
- Controllo d'integrità di Scoop tramite `scoop checkup`.
- Esportazione della configurazione in JSON.
- Creazione di un collegamento sul desktop.

### Strumenti aggiuntivi
- Cronologia delle operazioni con file di log.
- Backup e ripristino della configurazione tramite JSON.
- Analisi dello spazio occupato da cache e vecchie versioni.

## Requisiti

- Windows 10 o successivo.
- [Scoop](https://scoop.sh/) già installato e disponibile nel `PATH`.
- Windows PowerShell 5.1 o PowerShell 7 (o successivo).
- Un terminale PowerShell interattivo. Per la resa grafica consigliamo Windows Terminal o la console di Windows.

Lo script non richiede privilegi di amministratore per il normale utilizzo: le autorizzazioni necessarie dipendono dalle operazioni eseguite e dalla configurazione di Scoop.

## Installazione e avvio

1. Scarica il file `ScoopManagerTUI.ps1` da questo repository, oppure clona il repository:

   ```powershell
   git clone https://github.com/<utente>/<repository>.git
   cd <repository>
   ```

2. Apri PowerShell nella cartella in cui si trova lo script.

3. Se necessario, consenti l'esecuzione dello script per la sessione corrente:

   ```powershell
   Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
   ```

4. Avvia Scoop Manager TUI:

   ```powershell
   .\ScoopManagerTUI.ps1
   ```

L'impostazione della Execution Policy con ambito `Process` vale soltanto per la sessione PowerShell corrente e non modifica quella permanente dell'utente o del sistema.

## Utilizzo

All'avvio viene mostrata una dashboard con:
- versione di Scoop rilevata;
- numero di applicazioni installate;
- numero di bucket configurati;
- applicazioni attualmente in hold;
- stato dell'ultimo controllo aggiornamenti;
- percorso della directory principale di Scoop.

Seleziona il numero corrispondente alla funzione desiderata e segui le indicazioni mostrate a schermo.

Lo script individua la directory di Scoop tramite la variabile d'ambiente `SCOOP`; se non è impostata, utilizza il percorso predefinito `~/scoop`.

## Note importanti

- Le operazioni di installazione, aggiornamento, pulizia e disinstallazione modificano l'ambiente Scoop dell'utente.
- La disinstallazione utilizza l'opzione `--purge`, che rimuove anche i dati persistenti dell'applicazione. Verifica attentamente prima di confermare.
- La rimozione delle vecchie versioni e lo svuotamento della cache sono operazioni potenzialmente irreversibili.
- Il backup JSON è utile per esportare e ripristinare l'elenco di applicazioni e bucket; conserva comunque separatamente i dati importanti delle applicazioni.

## Log

Le operazioni registrate dallo script vengono salvate in:

```text
Logs/ScoopManager.log
```

La cartella viene creata automaticamente quando necessario.

## Contribuire

Segnalazioni, idee e contributi sono benvenuti. Prima di proporre modifiche, verifica che lo script continui a funzionare sia con Windows PowerShell 5.1 sia con PowerShell 7.

## Licenza

```text
MIT
```

---

Made with <3
