# Anweisung für den Agenten auf dem Intel NUC

## Geräte

Beide sind im Nutzerprofil unter Fernsteuerung (Remote-Zugriff) verbunden:

| Rechnername | Gerät | Rolle |
|-------------|-------|-------|
| `debi-nuc-gen-11` | Intel NUC | Zielsystem: Autoposter-Stack und Sicherungen |
| `debi13BROklapTOP` | HP ProBook 445 G7, Debian 13, …213 | Arbeitsrechner, hier läuft Grok Build |

Diesen Text dem Agenten geben, der auf dem NUC läuft.

```
Du bist der Agent auf dem Intel NUC. Erkläre Grok Build:
1) Welche Rolle hat dieser NUC im Setup?
2) Welche Dienste laufen darauf?
3) Wie ist er mit dem Netzwerk verbunden (LAN/WLAN)?
4) Wo liegen die n8n-Volumes und wie groß sind sie?
5) Unterstützt die Hardware System-Schnappschüsse?
Antworte knapp und in Stichpunkten.
```
