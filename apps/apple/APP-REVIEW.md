# App Review – demomodus («Prøv uten server»)

Apple avviste TestFlight-bygget etter Guideline 2.1(a): gjennomgangen fant ingen måte å se appens funksjoner uten en egen
Skjold-server. Appen har derfor en demomodus. Apple godtar den i stedet for en demokonto.

## Slik virker demoen

- Første oppsettskjerm har knappen **«Prøv uten server»** rett under den hvite «Fortsett»-knappen (iPhone, iPad, Mac og
  Apple TV).
- Appen åpnes med eksempelinnhold. En innebygd demo-server i appen svarer på alle forespørsler
  (`Shared/Demo/DemoURLProtocol.swift` og `Shared/Demo/DemoServer.swift`). Den reserverte verten `demo.skjold.invalid`
  når aldri nettet.
- Filmene er Blender Foundations åpne filmer (© Blender Foundation | CC BY). Videoene spilles direkte fra
  download.blender.org og archive.org. Plakater, bakgrunner og logoer tegnes i appen (`Shared/Demo/DemoArtwork.swift`)
  og er merket «DEMO».
- Fremdrift, «sett», favoritter og innstillinger huskes bare mens appen kjører. Demoen lagrer ingen server, token eller
  bruker.
- En liten «DEMO»-pille står i toppfeltet. «Avslutt demo» i Innstillinger går tilbake til oppsettet.
- Nedlasting, «Se sammen», Chromecast, Direkte-TV, administrasjon og «Søk og last ned» viser
  «Ikke tilgjengelig i demoen – koble til din egen Skjold-server.»

## Slik fyller du ut App Store Connect

1. App Store Connect → appen → **TestFlight** (eller versjonen under **App Store**) → **Test Information** /
   **App Review Information**.
2. **Sign-in required:** ikke kryss av. Feltene for brukernavn og passord står tomme.
3. **Notes:** lim inn teksten under «Review Notes» (på engelsk).
4. Send inn et nytt bygg som har demomodusen.
5. Svar på avvisningen i **App Review**-meldingen med teksten under «Svar til App Review».

## Review Notes (lim inn under «Notes»)

```text
Skjold Media is a client app for a self-hosted media server ("Skjold"). People run the Skjold server on their own
computer or NAS and connect the app to it with their own address. The app does not sell, host or provide any content
itself, and there is no shared account system – so we cannot give you a demo account.

Instead, the app has a built-in demo mode that needs no server and no sign-in. "Sign-in required" is therefore not
checked.

How to open the demo:
1. Launch the app. The first screen is "Koble til serveren din" (Connect to your server).
2. Tap "Prøv uten server" (Try without a server), directly below the white "Fortsett" (Continue) button.
   - iPhone and iPad: tap it.
   - Mac: click it.
   - Apple TV: move focus down to it with the Siri Remote and press the touch surface / select.
3. The app opens with sample content. A small "DEMO" label is shown at the top.

What you can try in the demo:
- Home ("Hjem") with "Fortsett å se" (Continue watching), next episodes and recommendation rows.
- Movies ("Filmer") and Series ("Serier") with filters (genre, unwatched, favorites) and sorting.
- Detail pages with seasons, episodes and cast. The cast names are fictional.
- Search ("Søk") for titles, genres and people.
- Playback. Progress is remembered while the app is running, so you can stop a film and resume it later.
- Mark as watched ("Merk som sett") and favorites.
- Settings ("Innstillinger"): playback quality, audio language and subtitles. "Avslutt demo" (Exit demo) returns to
  the first screen.

Features that need the user's own server – downloads, watch together ("Se sammen"), Chromecast, live TV, server
administration and "Søk og last ned" (request/download) – show a short message in the demo:
"Ikke tilgjengelig i demoen – koble til din egen Skjold-server." (Not available in the demo – connect to your own
Skjold server.) AirPlay works as usual.

Content: the demo videos are Blender Foundation's open movies – Big Buck Bunny, Elephants Dream, Sintel, Tears of
Steel, Cosmos Laundromat, Agent 327: Operation Barbershop and Spring – © Blender Foundation, licensed under Creative
Commons Attribution (CC BY). They are streamed directly from download.blender.org and archive.org. Posters and artwork
are drawn by the app itself and are marked "DEMO". The descriptions were written for the demo.

The app's interface is in Norwegian (Bokmål).
```

## Svar til App Review (lim inn som svar på avvisningen)

```text
Hello, and thank you for the review.

Skjold Media is a client for a self-hosted media server. Every user runs their own Skjold server at home, so there is
no shared account system, and a demo account on our side would not show the app the way users see it.

To make every feature reviewable, the new build has a demo mode that needs no server and no sign-in:

1. Launch the app.
2. On the first screen, "Koble til serveren din" (Connect to your server), tap "Prøv uten server" (Try without a
   server), directly below the white "Fortsett" (Continue) button. On Apple TV, move focus down to it with the remote.
3. The app opens with sample content: Blender Foundation's open movies (CC BY), streamed from download.blender.org
   and archive.org.

In the demo you can browse Home, Movies and Series with filters and sorting, open detail pages with seasons, episodes
and cast, search, play videos with remembered progress, mark titles as watched, add favorites and change settings.
Features that need the user's own server (downloads, watch together, Chromecast, live TV and server administration)
show a short "not available in the demo" message. "Avslutt demo" (Exit demo) in Settings returns to the first screen.

We have added the same steps to the Review Notes, and "Sign-in required" is not checked.

Thank you!
```

## Videoadressene

Hver film har to adresser. Feiler den første, ber spilleren om neste (reserveplanen i `PlayerController`: `noDirectPlay`
gir adresse 2, `forceTranscode` adresse 3). Siste reserve er Big Buck Bunny fra Internet Archive, så det alltid finnes
noe som spilles.

| Film | Første adresse | Reserve |
|---|---|---|
| Elephants Dream | download.blender.org/ED/elephantsdream-720-h264-st-aac.mov | archive.org/download/ElephantsDream/ed_1024_512kb.mp4 |
| Big Buck Bunny | archive.org/download/BigBuckBunny_124/Content/big_buck_bunny_720p_surround.mp4 | download.blender.org/peach/bigbuckbunny_movies/big_buck_bunny_720p_h264.mov (og BigBuckBunny_640x360.m4v) |
| Sintel | archive.org/download/Sintel/sintel-2048-surround.mp4 | archive.org/download/Sintel/sintel-2048-stereo_512kb.mp4 |
| Tears of Steel | download.blender.org/demo/movies/ToS/tears_of_steel_720p.mov | archive.org/download/Tears-of-Steel/tears_of_steel_720p.mp4 |
| Cosmos Laundromat | archive.org/download/cosmos-laundromat/Cosmos%20Laundromat.mp4 | archive.org/download/CosmosLaundromatFirstCycle/… (1080p).mp4 |
| Agent 327 | archive.org/download/agent327operationbarbershop/agent327-1080.mp4 | archive.org/download/agent327operationbarbershop/agent327.mp4 |
| Spring | archive.org/download/springopenmovie/springopenmovie.mp4 | download.blender.org/demo/movies/SP/spring_hd.mp4 |
| Sintel – trailer | download.blender.org/durian/trailer/sintel_trailer-720p.mp4 | …/sintel_trailer-480p.mp4 |
| Big Buck Bunny i lommeformat | download.blender.org/peach/bigbuckbunny_movies/BigBuckBunny_320x180.mp4 | archive.org/download/BigBuckBunny_328/BigBuckBunny_512kb.mp4 |
| Smakebiter, episode 3 (Elephants Dream i 480p; tittelen er generisk med vilje) | download.blender.org/ED/elephantsdream-480-h264-st-aac.mov | archive.org/download/ElephantsDream/ed_hd_512kb.mp4 |

Adressene kunne ikke sjekkes fra byggmiljøet (nettverket stopper vertene). Test avspillingen på en enhet før bygget
sendes til Apple.
