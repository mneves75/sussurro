"""Regenerate the word lists for swipes, completions and corrections. See THIRD_PARTY_NOTICES.md.

usage: generate_glide_words.py [--candidates FOLDER | --completion-pairs]

--completion-pairs works offline. Its only inputs are the original synthetic Brazilian Portuguese
and US English fragments in CompletionPhrases-{pt,en}.txt, authored for Sussurro under the project
license. No third-party data, user logs, replay or held-out files. Exclude these fragments from evaluation.
Each line is independent. Count adjacent NFC lowercase words, preserving accents. Require three distinct
lines of support. Counts measure support in these examples, not population frequencies. Display spelling
comes from the shipped lexicon. Report the UTF-8 payload separately from Swift dictionary overhead.

--candidates only writes the words that need a verdict from iOS, as pt.txt and en.txt. Pass that folder to
Scripts/keyboard-replay/replay.py --unknown, which rewrites Scripts/Unknown-*.txt.
"""
import argparse
import gzip
import math
import re
import struct
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
from pathlib import Path
from unicodedata import normalize
from urllib.request import urlopen

GITHUB = "https://raw.githubusercontent.com"
SUBTITLES = f"{GITHUB}/hermitdave/FrequencyWords/525f9b560de45753a5ea01069454e72e9aa541c6/content/2018"
WEB = f"{GITHUB}/rspeer/wordfreq/912caf64b657478d1dff1138efdc078947d54bb1/wordfreq/data"
NEWS = f"{GITHUB}/anomalyco/hex/2baf27306a740465bf9f664111dd1347b7c515d4/ios/HEXKeyboard/TypingModel"
SOURCES = {
    "pt_br": (f"{SUBTITLES}/pt_br/pt_br_50k.txt", "a61d6f2ede97c5daad5fb3907b72a228f0aff12668be6d24da590d20804fa611"),
    "en": (f"{SUBTITLES}/en/en_50k.txt", "5351ff405b1126ef555791dd4d9798a48e3e9a501a9fc481a9da957752cfb458"),
    "web": (f"{WEB}/large_pt.msgpack.gz", "7d764586bca6262f554d5fa77ad8e6841ef42534776e70558065140853660ce2"),
    "news": (f"{NEWS}/pt.hextm", "47d62f6ea99e8b716dc4e3d944d8c2856fd0ff472e5bb54e09673480ffd72fcf"),
    "rarer news": (f"{NEWS}/pt.valid", "fcb18162dca10b3c0d4d6436c7174c1984a4b9197cda963fa2d09def4ba01dd9"),
    "capitals": (f"{NEWS}/pt.capitals", "b73bd79c8ec16f073c8624d72b0a9bff594a9bbb9c395feab27c0221efbdd9f4"),
    "web_en": (f"{WEB}/large_en.msgpack.gz", "dffae8066b78dce0a6667cf5f58e567054f902674667090a7ac8a8a44628b05c"),
    "news_en": (f"{NEWS}/en.hextm", "77d9d93dfa85cc3c27fc139b17934408d41014d3144fa2f66a7030f8f11972cd"),
    "rarer_en": (f"{NEWS}/en.valid", "e0325303ed8a29a6eafe11f41d4f3dae124fa3be91dda4bde9d902cdcb63d93a"),
}
SCRIPTS = Path(__file__).resolve().parent
OUTPUT = SCRIPTS.parent / "ios" / "SussurroKeyboard"
OUTPUTS = ("pt_br", "en")
# Subtitles sound like speech, the web like messages and news like writing. This mix came closest to the word
# frequencies of Brazilian shop reviews and Tatoeba sentences.
WEIGHTS = {"pt_br": 0.6, "web": 0.3, "news": 0.1}
# How many subtitle words count as known without another source.
LIMIT = 40_000
WEB_EXTRA_LIMIT = 80_000
LAST_OCTAVE = 14  # Octave 15 holds the vulgar words.
# Everyday terms rank at least this high, because film subtitles rarely mention invoices.
EVERYDAY_RANK = 3_000
# Names rank low, so “julia” is not forced into “Júlia”.
NAME_RANK = 20_000
# News writes these percent of a name's uses with a capital. 94 also stands for a rare word that never lacks it.
NAME_SHARE = 94
SINGLE_LETTERS = {"pt_br": {"a", "e", "o", "é", "à"}, "en": {"a", "i"}}

# Subtitles split “don't” into “don” and “'t”. Give the count back to the whole word.
CONTRACTIONS = {stem: stem + "'t" for stem in (
    "ain aren couldn didn doesn don hadn hasn haven isn mightn mustn needn oughtn shouldn wasn weren wouldn").split()}
# Upstream splits the English ones into two ordinary words. Subtitles avoid the Portuguese ones, unlike messages.
JOINED = {"pt_br": "tá tô né pra pro cê",
          "en": "I'm it's that's you're I'll can't he's I've we're she's what's let's there's they're I'd won't we'll you'll"}
JOINED_RANK = 200
RARER_JOINED = {"pt_br": "", "en": """you've they've who's where's how's here's when's she'd he'd they'd you'd we'd it'd who'd there'd
    he'll she'll they'll it'll that'll there'll who'll would've should've could've might've must've ma'am o'clock y'all"""}

# Subtitles keep spellings from before the 2009 Portuguese reform: “idéia”, “vôo”, “lêem”, “tranqüilo”, “pára”.
REFORM = {"en": [], "pt_br": [(re.compile(old), new) for old, new in (
    (r"(?<=[gq])ü(?=[eiéíê])", "u"), (r"êem$", "eem"), (r"ôo(?=s?$)", "oo"), (r"é(?=i(?:[ae]m?s?|os?|[cd][aeo]s?)$)", "e"),
    (r"ó(?=i(?:[ae]m?s?|os?|[cd][aeo]s?)$)", "o"), (r"^pára$", "para"), (r"^pêl(?=os?$)", "pel"), (r"^pól(?=os?$)", "pol"),
    (r"^pêra$", "pera"), (r"(?<=i)ú(?=ra$)", "u"))]}
# Misspellings, scanning errors and spellings used only in Portugal. Unlisted words can still be typed.
UNLISTED = {
    "pt_br": """nâo näo nào prá aquí daquí alí atê tambêm estã estâ està êle voçê vocé voc vocecirc páre açucar alguêm ninguêm denovo porfavor
        começe começei licensa idêia sêrio sería podería quería quere qué sózinho polícial policía hamburguer doláres nôs entã entâo fêz sím día días
        cairam sairam compania quizer talves lsso lsto ihe ihes eie lorque eacute natilde ãhn primero senor semper pero signe teem juíz biquini
        microondas mamã acção acções acto actos camião chegámos cerimónia cerimónias connosco correcto correcta directamente directo direcção
        demónio demónios exactamente encontrámos electricidade eléctrica eléctrico espectáculo exacto género génio óptimo óptima óptimos oxigénio
        prémio prémios projecto projectos protecção quilómetros registo secção económico económica actor actriz actores objectivo colecção
        actividade actividades activo activa actual actualmente reacção selecção bebé bebés puto telemóvel autocarro agos cady dov joo
        âs hà tú suiça ão ea eo ví ía nã helô germanabh samuholmes
        of to in on is this with know not at up how out him am by from an look make more off over does maybe try knew knows looks quite while sister
        ain didn doesn haven isn wouldn""",
    "en": """aii aint ajob allright alot areyou atleast butyou childrens couid didnt doa doesnt dont doyou everytime eveything eveyone faii fiind
        fiirst forthat forthe forthis foryou foryour goingto gruntlng happend havent iast iaw ieast iearn ieft iet ifhe ifwe ifyou iife iike
        iittle iive ijust infront ionger iong iook iot iou iove isnt itjust itwas knowwhat ljust lmpossible lnspector nder noa noone notjust
        ofa ofcourse ofher ofhere ofhis ofit ofthat ofthe ofthem ofthis ofyou ofyour oome orry overthere probst rong sory srjanapala subxpacio
        thankyou thatyou theyre thinkyou tlhe toyou untill upto wantto whatyou wory wouid yeogu youll youre yourfather yourjob youve yöu yöur
        ake ang doi evey hae hou hye lik lok mouch noi noo oan ood oot tha ther thi ust yaah""",
}
# A listed word is never replaced, so names, foreign words and scraps that look like slips leave both lists.
NOISE = """adn aish alexx allo als amaar andi ans aoi arr ayn bein bly bok bren cas cee comme csu cui dax deo det deux dex dima dio dios diya dok
    dui emi ena eoe ese eun faa fai falk farr fei foa gae gai gao garde gyu hao heo helo hoh indu ist jae jas jem jer jos kal kan kao kau
    kee kidd lal ley lor mada mak mann mee mei minh mla mme mogo mok mori mou muy nae nai nak neela nelle nen nim onn pak pasa pda pla pres
    pyo qur rach rae rao rea rie ros sae sanna sas saya sdi semper sha shen shou sil siu sri sta suh sven tak toi tok tre tte tyr vee ven
    wei wer wil xia xie yao yoo yuu zim zou"""

# iOS rejects these or “corrects” them into other words. Listing them protects the spelling.
SHARED = """iPhone iPad iPod iMac AirPod AirPods iCloud FaceTime iMessage iOS macOS watchOS WhatsApp TikTok LinkedIn YouTube GitHub ChatGPT OpenAI
    Figma Canva Trello OneDrive PayPal eBay Xiaomi HBO Deezer BMW CEO CTO CFO KPI KPIs OKR OKRs ROI SaaS Linux HDMI FAQ CRM ERP NYC FBI MBA PDF
    API APIs URL HTML DNS GPT NFT NFTs USB GPS NBA NFL NSA CNN MTV IRS NGO EMT MMA UFC CPR MRI OCD TSA IMF
    Bluetooth iPhones iPads iPods Claude Xcode SwiftUI TypeScript Cloudflare Tailscale Instagram Netflix Spotify Airbnb"""
SHORTHAND = {
    "pt_br": """zapzap aff affs nois zueira zoeira stalkear shippar printar coworking vei véi véio ocê pras prum pruma aee eae iae coé uai uia vish vishe vixi afe affz
        arre oxente dae daê noix tamos demorô parça parças parca mangar cerva sextou sabadou mitou mitar tranks findi findis
        finde miga migas mamis papis mozão mô namo namô niver nivers aniver sáb obs adm adms prof profa profas
        profs tranqui tranquis bugar bugou bugado bugada lacrar lacrou hypado shippo stalkeando printei postei deletei googlar farmar upar
        brigadão brigadinho simbora bóra topzera corote whats loko loka lokos valew csgo ips zap
        CPF CNPJ CNH IPVA IPTU INSS FGTS IRPF ENEM USP PUC UFRJ UFRN FGV SENAI SENAC SESI ONU EUA STF STJ STM PGR CVM BNDES IBGE IBAMA OAB
        CLT ISS IPCA COFINS CSLL CDB DANFE SAMU UBS TDAH EAD MST RG RH RJ SP BH CEP UTI AVC TPM HD DJ QG MEI NFe
        PIB PEC PSDB PMDB MDB PSB PSOL PCdoB PDT LGBT CBF MPB SBT UOL OMS ESPN TSE TCU ICMS UFMG UFRGS UFSC UFPR UFBA UERJ CNPq FHC
        iFood Nubank Itaú PicPay PagSeguro Shopee Shein Magalu Globoplay Sebrae Selic OLX Renner BTG Bradesco Santander Sicredi Sicoob Rappi Anatel Procon Detran Copom
        LEDs HDR DDR Casio Inspiron Marinex""",
    "en": """ngl dms dm icymi wip pov pto eow lmk tbh idk idc istg hmu imo btw brb thx ty rn irl fr ofc fomo afk tho sus simp cringe cringey yeet finna
        periodt grats cis devs NASA DIY SSN CST GMT HIIT Maxx Lyft Venmo Publix Sephora Ulta LLM LLMs SDK CLI GPU CPU SSD""",
}
# Consonant chat abbreviations stay as typed (unoffered `?`), never hijacking ordinary typos like “amga” → “amgs”.
PROTECTED_SHORTHAND = """tb tbm tbem pq pqê prq oq oque rs rsrs kkk hj qm qq qnd qdo qndo qto qnt qts qlqr nd nda td tds tdo tda bj bjo bjos bjao abç abçs att
    mt mta mto mts mn msm msma sv tp tlg tlgd tmj kd jg nn vlw vlws flw flws fmz obg obgd obgda pfv pfvr amnh mds sdd sdds sla slk slc dpois dps ngc ngm
    ctg cmg ctz dnv dms mlhr mlr nss pdc pdp plmdds pprt pse rlx sqn vdd vms kra cmo cnt dsclp fzr qro smp wpp msg msgs fdds ndd amg amgs mlk mlks bdia
    btarde bnoite porq soh""".split()

# These are no ordinary words, so Space adds the capital. iOS turns “rodrigues” into “Rodriguez”.
NAMES = {
    "pt_br": """Coreia Troia Crimeia Judeia Galileia Pompeia Órion DNA HIV Brasília Bahia Goiás Paraná Ceará Sergipe Alagoas Maranhão Piauí
        Rondônia Roraima Tocantins Amapá Paraíba Pernambuco Goiânia Curitiba Manaus Maceió Aracaju Cuiabá Teresina Florianópolis Floripa
        Olinda Niterói Guarulhos Sorocaba Uberlândia Uberaba Paraty Copacabana Ipanema Leblon
        Antônio Sebastião Fábio Fabiano Fabiana Márcio Márcia Sérgio Cláudio Cláudia Vinícius Otávio Benício Cauã Kauã Kauan Vitor Murilo Gael
        Ravi Enzo Davi Heitor Thiago Tiago Matheus Mateus Eduarda Eliane Cristiane Cristiano Tatiane Priscila Débora Isabela Rafaela Natália
        Letícia Jéssica Júlia Sônia Mônica Valéria Flávia Flávio Heloísa Cecília Lívia Maitê Giovana Giovanna Luana Juliana Juliano Fernanda
        Camila Vanessa Viviane Raquel Rebeca Yasmin Beatriz Larissa Aline Luciana Luciano Mariana Adriano Renan Renato Rogério Josué Duda Tião
        Rodrigues Fernandes Mendes Freitas Viana Assis Gonçalves Gomes Lopes Alves Nunes Soares Tavares Magalhães Guimarães Araújo Souza Sousa
        Siqueira Queiroz Azevedo Cavalcanti Cavalcante Peixoto Macedo Brito Fonseca Medeiros Andrade Barbosa Cardoso Teixeira Moreira Corrêa
        Duarte Borges Moraes Vasconcelos Bittencourt Figueiredo Coutinho Dantas Lacerda Menezes Nóbrega Pacheco Paiva Pimentel Sampaio Santana
        Saraiva Toledo Valadares Vargas Xavier Braga Camargo Damasceno Galvão Guedes Henriques Maciel Mattos Meireles Mello Muniz Rangel
        Rezende Resende Salles Seixas Veloso Vidal Vilela Dutra Goulart Drummond Ferreira Monteiro Melo Leandro Edson Bruna Antonella Mirella
        Flamengo Corinthians Botafogo Coritiba Paysandu Athletico Neymar Pelé Brasileirão Maracanã Morumbi Pacaembu
        Brasil Canadá Polônia Croácia Angola Moçambique Austrália Malásia Guiné Florença Cairo Vaticano Moscou
        Ivo Nei Ney Edu Gui Sá Itu Rafael Bruno Daniel David Guilherme César Helena Catarina Mauro Celso Tomé
        Almeida Martins Silveira Abreu Petrobras Bolsonaro Dilma Anvisa Unicamp Unesp""",
    "en": "",
}
# Many of these are ordinary words too: “they march”, “500 mg”, “eu caio”. The keyboard only offers the capital.
CAPITALIZED = {
    "pt_br": """Deus John Jesus TV Paul Max Steve Paris Adam Nick Maria Cristo França Anna Kate Taylor China CIA Índia Bíblia Flórida Hércules
        Dana Twitter Facebook SMS CD Einstein Suíça Marina Páscoa Marcos DVD Napoleão Google Júpiter Moisés Atlântico Vênus
        Judas Apple YouTube Mercúrio Ártico Genebra Síria Salomão Mediterrâneo PC Recife Nilo Islã Gales Arábia Bretanha
        Patrícia Galileu Andrômeda Alcorão Plutão Himalaia Líbia Meca Kremlin Antártica Pérsia Coliseu PlayStation Vasco
        Microsoft SUS MEC UPA CRAS CREA ITA ONG ONGs MG POA BSB Ribeiro Barros Cunha Moura Nogueira
        Caio Rui Augusto Cuba Campinas Amazonas Filipinas Indonésia Argentina Armênia Sérvia Gana Adidas Adobe Yahoo Orkut Correios WordPress MotoGP Nutella Safari LED Uber""",
    "en": """I God OK Mr John Jack Sam David TV Joe Mike Tom Peter Ben English French Mrs Christ Henry Harry Bob Jimmy Tony Lee
        German Johnny Martin Roger Dr Anna Kate Dave Smith China Jenny Carl Christian Carter Ted Eve Japan Taylor Jones Robin
        Hitler Terry Molly Carol Sally Jean Roman Bruce Roy Germans Parker Kong Betty Bible Jewish Ken Jews Greek Maya Latin
        Alexander Nelson Willie Jersey Catholic Soviet Caesar Dutch Ford Jill Dana Thanksgiving Khan Franklin Halloween Jew Satan
        Ms Pacific Turner Brazil Hans Jessie Muslim Meg Teresa Buddha Mona Facebook Asian AIDS Ming Broadway CD Potter Easter
        Napoleon Romans DVD Susie Mimi Oxford Shanghai Holland Christians UK Newton Atlanta Muslims Olympic Olympics Google Hamlet
        Islam Zeus Twitter Danish UFO Greeks Amazon Wales Christianity Mediterranean Arabs Titanic Cinderella YouTube Turks Islamic
        Martian PC Buddhist Renaissance Chile Frenchman Mandarin Panama Morocco Nile Victorian Protestant Tibet Alps Achilles
        Europeans Confederate Socrates Africans Koran Fuji Buddhism Filipino Spaniard Antarctic Serbs Argentine Asians Chilean
        Irishman Xbox PlayStation Judaism Taiwanese Wikipedia Westerners GPS SMS SEO USA March August EST IPA IPAs Feb Apr Jul Aug Sep Sept Oct Nov
        Dec Tues Thu Thurs Fri""",
}

# News writes these with a capital because of a person, a place or a title, or iOS only knows them that way. People also use
# them as ordinary words. All other names that iOS accepts in lowercase were read and are rare as words.
ORDINARY = set("""unidos santa copa câmara senado congresso globo minas constituição grosso supremo rocha coelho cruzeiro machado latina duque
    barão dourados planalto pires pinheiro pinheiros falcão carneiro marechal rosário imperatriz chapada cascavel gaga martini magazine cine
    gazeta alvorada castor campina timão margarida ratinho jaguar leitão nenê visconde santíssima pinho arcanjo condor albino pontifícia ribeira
    laranjeiras esplanada araucária metodista barreiro formoso jota desportos rosinha garças pontal garrido cravinhos pestana serrinha mol pita
    pezão vargem betão chapadão negrão limoeiro azulão parreira copinha boqueirão mariquinha círio gameleira carreiro dália difusora medianeira
    acácias telégrafos rasca sextante cocal luxa compadecida frutal globinho sapão roncador calafate macuco jaguara mosqueiro açucena hosana
    vivendas pimenteiras bruaca lapas riozinho promissão conservatória belgo mistral lampreia diorama telhada palmeirinha lavor rocas pedregal
    mariquita moreia marreca canelinha vargens testinha jaguares ginástico repartimento gigantinho gigantão bodinho rêmora loteca jarrão laranjão
    tourão fuminho coqueirinho moscardo algodoal sabadinho congro peta estopinha caporal lomba estiva miradouro sapucaia fazendão berilo cambraia
    sr srs sra dr dra ribeirão aparecida bale biz tab record
    república defensoria covas caldas catar correia liceu ananás coser concórdia defraudações expedicionária fricote gorgulho interamericano
    intersindical metabologia moreninhas pinacoteca politécnica presbiteriana rodagens santíssimo sismológico temporão tisiologia transpacífico
    tchê rupias azeri azeris imaculados imaculadas letão evangelístico hobbits zapatista dalit dashboards kpop safaris dinos trojans cajon
    ayatollah estelas""".split())

# Never suggest these. The lists keep them under octave f, so nothing replaces one that was typed.
HIDDEN = {language: re.compile(pattern) for language, pattern in {
    "pt_br": r"caralh|porras?$|porrad|merd|fod[aeiou]|fud[aeiou]|put[ao]s?$|putinh|putari|puteir|prosti[bt]|bucet|bocet|cus?$|cuz[ao]"
             r"|cacete$|piroc|bost[aei]|cag[aou](?!e$)|mij[aeo]|vadi[ao]|vagabund|arrombad|babac|retardad|sapatao|crioul|mulat|punhet|boquet"
             r"|chup[aeo]|trep[aeo]|tesao|tesud|goz[aeo]|bund(?:as?$|ao|inh|oes)|rab(?:os?|inhos?)$|xoxot|xot|xerec|siriric|brox[ae]|esporr|esperm|penis"
             r"|vagin|porn|orgasm|erec[ao]|masturb|estupr|escrot|corn[ao]s?$|cretin|imbeci|idiot|canalh|safad|piranh|viad(?:o|inh)"
             r"|vead(?:o|inh)|bichas?$|bichinha|biscates?$|sacan|bordel|cafetao|cafetoes|peit(?:os|oes|inho)|paus?$|pic(?:a|ao|oes)$|pintos?$|aleijad|transa(?!c)"
             r"|peid|maricas?$|babaq|neg(?:ao|ona)|neguinh|negrinh|bastard|anus$|c[ou]lhoes$|cabrao$|cabroes$|clitor|semen$|pentelh"
             r"|trans(?:ou|ei|o|em)$|otari|desgracad|nazi|suicid|pedofil|macaca|pta$|pila$|mamad(?:as?|inhas?)$|xan(?:a$|inh)|grel(?:ho|os?$)|vibrador|suruba|orgi[ao]s?$|bacana(?:l|is)$"
             r"|boiola|baitola|quenga|cabac(?:o|inho)|traveco|incest|zoofil|necrofil|ejacul|felacao|tet(?:as?|inhas?)$|tarad|meretriz|bundud|rabud|fdp$|pqp$|vsf$|vtnc$|krlh?$",
    "en": r".*(?:fuck|shit(?!a))|motherf|bullsh|bitch|asshol|arse(?:s?$|hole)|ass(?:es)?$|(?:dumb|jack|bad|smart|kick)ass|cunt|cocks?$|cocksuck"
          r"|cock(?:ed|ing)$|dick(?:s?$|head|ie|y)|pricks?$|puss(?:y|ies)$|whor|slut|nigg|fag|dyke|bastard|tits?$|titt|boob|porn"
          r"|penis|vagin|cum$|jizz|jerk(?:s|ing|ed)?$|blowjob|handjob|wank|twat|bollock|bugger|goddam|damn|crap|piss|retard|spics?$"
          r"|chink|gook|coons?$|paki$|trann|homos?$|queer|horny|orgasm|erect|masturb|rap(?:e|ed|es|ing|ists?)$|dildo|hooker|prostitut"
          r"|nazi|semen|sperm|anal$|anus|nude|naked|sexy|skank|turd|poop|butts?$|butthole|scrotum|testicl|genital|clit|suck|hell$"
          r"|idiot|moron|suicid|molest|pa?edophil|incest|fart(?:s|ed|ing)?$|douche|merde$|boner|milf|org(?:y|ies)$|poof$|poon$|mong$"
          r"|tosser|spunk$|pubes$|threesome|shag(?:s|ged|ging)?$|sodding|humping$|hoe?s?$|honky$|wop$|japs?$|krauts?$|midgets?$|nipples?$"
          r"|ejacul|gangbang|necrophil|sodom|vibrator|wetback|lesbos?$|sexpot|sext(?:s|ing|ed)?$|spastics?$|rapers?$|anally$|assed$",
}.items()}
# iOS guesses these too, although most are missing from the sources above.
HIDDEN_WORDS = {
    "pt_br": """qualira boga furico brioco xexeca xavasca baitolagem bichona bichice biba sapatões sapatona fanchona quengo rameira marafona michê
        putona meretrizes prostíbulo bordéis bosteiro cuzinho bucetão caceta chupadora tesões esporra esporrar esporrada bunduda rabão rabuda
        rabudo peituda enrabar enrabado enrabada cornudo cornuda chifrudo chifruda escrotidão mongoloide debiloide galinhagem cafetina cafetinas gigolô
        zoófilo necrófilo sodomia sodomita sodomizar felação cunilíngua pentelha pentelhar pentelhudo cagona caganeira lazarento carcamano
        broxar broxou broxada brochada chota pinguelo cabaço cabaçudo lambisgoia mocreia baranga tribufu aidético aidética sirigaita rampeira
        fiofó viadagem grelo culhão bimba bilau piriguete periguete biscate mulata mulato crica tição bugre bugres cacetes""",
    "en": """asshat whorish lesbo trannies sissy sissies rimjob spick negress pickaninny honkey honkies redskin squaw mulatto mulattos spastic spaz
        spazzes mongoloid cretin vibrator scrotal pedophilia sodomy sodomize sodomite fellatio cunnilingus bestiality necrophilia zoophilia
        bukkake smut smutty slapper bellend nympho nymphomaniac floozy floozies strumpet harlot trollop bimbo weenie nutsack ballsack gonads
        crackhead dammit sambo injun quim hussy anally assed ejaculate ejaculated ejaculates ejaculating ejaculation ejaculations ejaculatory
        gangbanger gangbangers lesbos necrophiliac necrophiliacs necrophilic raper rapers sexpot sext sexting sexts sodomites sodomized
        sodomizes sodomizing spastics vibrators wetback wetbacks
        arsed pedo pedos thot thots cuck cucks hentai negroid erotica kike kikes sonofabitch""",
}

# The patterns above also match these harmless words.
HARMLESS = set("""maricá transamazônica transamazônico transalvador transamérica xote xotes babaçu aleijadinho trepadeira trepadeiras cágado
    cágados transatlântico transatlânticos transatlântica transatlânticas treponema babaçulândia nazireu espermatozoide espermatozoides""".split())


def fold(word):
    return normalize("NFD", word).encode("ascii", "ignore").decode()


def terms(name):
    return normalize("NFC", (SCRIPTS / f"{name}.txt").read_text(encoding="utf-8")).split()


def modern(language, word):
    for old, new in REFORM[language]:
        word = old.sub(new, word)
    return word


def merged(language, counts):
    """Modern spellings, most frequent first."""
    result = {}
    for word, count in counts.items():
        word = modern(language, normalize("NFC", word.lower()))
        result[word] = result.get(word, 0) + count
    return dict(sorted(result.items(), key=lambda item: -item[1]))


def read_subtitles(data):
    return {word: int(count) for word, count in (line.split() for line in data.decode().splitlines())}


def read_web(data):
    """Wordfreq stores one list of words per hundredth of a power of ten, in gzipped MessagePack."""
    data, at = gzip.decompress(data), 0

    def number(size):
        nonlocal at
        at += size
        return int.from_bytes(data[at - size:at])

    def value():
        nonlocal at
        kind = number(1)
        if kind < 0x80:
            return kind
        if kind < 0x90:
            return {value(): value() for _ in range(kind & 15)}
        if kind < 0xA0 or kind in (0xDC, 0xDD):
            return [value() for _ in range(kind & 15 if kind < 0xA0 else number(2 if kind == 0xDC else 4))]
        size = kind & 31 if kind < 0xC0 else number({0xD9: 1, 0xDA: 2}[kind])
        at += size
        return data[at - size:at].decode()

    _, *buckets = value()
    return {word: 10 ** (-hundredths / 100) for hundredths, words in enumerate(buckets) for word in words}


def read_news(data):
    """Hex's model starts with its words and their costs in eighths of a nat. The word pairs that follow are not used."""
    magic, version, count, _, _, alphabet = struct.unpack_from("<6I", data)
    if (magic, version) != (0x4D545848, 3):
        raise ValueError("Unknown news model")
    letters = {code: chr(scalar) for scalar, code in struct.iter_unpack("<IB3x", data[28:28 + 8 * alphabet])}
    starts = 28 + 8 * alphabet
    offsets = struct.unpack_from(f"<{count + 1}I", data, starts)
    costs = data[starts + 4 * (count + 1):][:count]
    text = data[-offsets[-1]:]
    return {"".join(letters[code] for code in text[offsets[i]:offsets[i + 1]]): math.exp(-costs[i] / 8) for i in range(count)}


def read_table(data):
    return {word: int(value) for word, value in (line.split("\t") for line in data.decode().splitlines())}


def read_word_list(data):
    return {word: 1 for word in data.decode().split()}


READERS = {"web": read_web, "news": read_news, "rarer news": read_table, "capitals": read_table,
           "web_en": read_web, "news_en": read_news, "rarer_en": read_word_list}


def download(name):
    url, checksum = SOURCES[name]
    with urlopen(url, timeout=40) as response:
        data = response.read()
    if sha256(data).hexdigest() != checksum:
        raise ValueError(f"Upstream checksum changed for {name}")
    return data


def is_spelled(language, word):
    return (word.isalpha() and len(fold(word)) == len(word) <= 20 and max(word) <= "ÿ"
            and (len(word) > 1 or word in SINGLE_LETTERS.get(language, ())))


def without_bare_twins(words, counts):
    """Drop misspellings such as “nao”, but keep real pairs such as “esta” and “está”."""
    twins = {}
    for word in words:
        twins[fold(word)] = max(twins.get(fold(word), 0), counts[word])
    return [word for word in words if word != fold(word) or counts[word] >= 0.1 * twins[word]]


def conjugations(infinitive):
    """What people write about themselves and others with a regular verb. Brazilians rarely write “tu” forms."""
    stem, vowel = infinitive[:-2], infinitive[-2]
    if vowel == "a":
        soft = {"c": stem[:-1] + "qu", "g": stem + "u", "ç": stem[:-1] + "c"}.get(stem[-1], stem)
        return {soft + ending for ending in "ei e em emos".split()} | {stem + ending for ending in """o a amos am ou aram ava avam ávamos
            arei ará aremos arão aria ariam aríamos asse assem ássemos armos arem ando ado ada ados adas""".split()}
    past = "eu" if vowel == "e" else "iu"
    return {stem + ending for ending in f"i {past} ia iam íamos {vowel}mos ido ida idos idas e em o a am amos".split()} | {
        stem + vowel + ending for ending in "ram rei rá remos rão ria riam ríamos sse ssem rmos rem ndo".split()}


def diminutive_bases(word):
    """“Rapidinho” comes from “rápido” and “cafezinho” from “café”, both without their accents."""
    ending = re.search(r"z?inh[ao]s?$", word)
    if not ending or ending.start() < 3:
        return set()
    stem = fold(word[:ending.start()])
    hard = re.sub(r"qu$", "c", re.sub(r"gu$", "g", stem))
    return {stem, *(root + vowel for root in (stem, hard) for vowel in ("", "a", "o", "e"))}


def derived(words, web):
    """Regular verb forms, plurals, adverbs and diminutives that people use on the web but newspapers do not."""
    forms = set().union(*(conjugations(word) for word in words if len(word) >= 4 and word.endswith(("ar", "er", "ir"))))
    for word in words:
        if len(word) >= 4:
            if word.endswith("ção"):
                forms.add(word[:-3] + "ções")
            elif word.endswith("são"):
                forms.add(word[:-3] + "sões")
            elif word.endswith("vel"):
                forms.add(word[:-1] + "is")
            elif word.endswith("al"):
                forms.add(word[:-1] + "is")
            elif word.endswith(("a", "e", "o")):
                forms.add(word + "s")
                if word.endswith("a") and len(word) >= 5:
                    forms.add(word + "mente")
    bases = {fold(word) for word in words}
    return [word for word in web if word not in words and (word in forms or diminutive_bases(word) & bases)]


def candidates(sources):
    """The words that may enter each list with their frequencies, and the vulgar words that people use."""
    spoken = {language: merged(language, sources[language]) for language in OUTPUTS}
    web, news = merged("pt_br", sources["web"]), merged("pt_br", sources["news"])
    web_en, news_en = merged("en", sources["web_en"]), merged("en", sources["news_en"])
    mixed_pt = {}
    for name, source in (("pt_br", spoken["pt_br"]), ("web", web), ("news", news)):
        total = sum(source.values())
        for word, count in source.items():
            mixed_pt[word] = mixed_pt.get(word, 0) + WEIGHTS[name] * count / total
    mixed_en = {}
    for name, source in (("pt_br", spoken["en"]), ("web", web_en), ("news", news_en)):
        total = sum(source.values())
        for word, count in source.items():
            mixed_en[word] = mixed_en.get(word, 0) + WEIGHTS[name] * count / total
    written_pt = [word for word in dict.fromkeys([*news, *sources["rarer news"], *list(web)[:WEB_EXTRA_LIMIT]])
                  if word in web and len(word) > 3]
    ordinary = [word for word in written_pt if sources["capitals"].get(word, 0) < NAME_SHARE]
    written_pt += derived({*ordinary, *list(spoken["pt_br"])[:LIMIT]}, web)
    written_en = [word for word in dict.fromkeys([*news_en, *sources["rarer_en"], *list(web_en)[:WEB_EXTRA_LIMIT]])
                  if word in web_en and len(word) > 3]
    used = {"pt_br": [*spoken["pt_br"], *written_pt], "en": [*spoken["en"], *written_en]}
    # Brazilian subtitles hold English words too, and the other way around.
    hidden = {word for language, words in used.items() for word in words if HIDDEN[language].match(fold(word))} - HARMLESS
    hidden.update(*(words.split() for words in HIDDEN_WORDS.values()))
    vulgar = {language: [word for word in dict.fromkeys([*words, *HIDDEN_WORDS[language].split()]) if word in hidden and word.isalpha()]
              for language, words in used.items()}
    listed = {}
    for language, words in (("pt_br", spoken["pt_br"]), ("en", spoken["en"]), ("written_pt", written_pt), ("written_en", written_en)):
        base_lang = "en" if language in ("en", "written_en") else "pt_br"
        unlisted = hidden.union(NOISE.split(), UNLISTED[base_lang].split())
        words = [word for word in words if is_spelled(base_lang, word) and word not in unlisted]
        counts = spoken[base_lang] if language in ("pt_br", "en") else (mixed_en if base_lang == "en" else mixed_pt)
        listed[language] = without_bare_twins(words, counts)
    spoken = {language: {word: spoken[language][word] for word in listed[language][:LIMIT]} for language in OUTPUTS}
    return {
        "pt_br": {word: mixed_pt[word] for word in [*spoken["pt_br"], *listed["written_pt"]]},
        "en": {word: mixed_en[word] for word in [*spoken["en"], *listed["written_en"]]},
    }, spoken, vulgar


def verdicts(language):
    """How iOS writes the words that it rejects in lowercase, or None for those that it does not know at all."""
    forms = {word.lower(): word for word in terms(f"Unknown-{language}")}
    return {word: None if form == word else form for word, form in forms.items()}


def spellings(found, spoken, sources):
    """How the keyboard writes each word. None marks one that nobody vouches for: it only stays as typed."""
    portuguese, english, shares = verdicts("pt_br"), verdicts("en"), sources["capitals"]
    ranks = {language: {word: rank for rank, word in enumerate(sorted(words, key=lambda word: -words[word]), 1)}
             for language, words in found.items()}
    reviewed = {*terms("Reviewed-pt_br"), *terms("Everyday-pt_br")}
    reviewed_en = set(terms("Everyday-en"))
    result = {"pt_br": {}, "en": {}}
    for word in found["en"]:
        spelling = english.get(word, word)
        if word in reviewed_en:
            spelling = word
        elif spelling is None and word not in spoken["en"]:
            continue  # Drop web/news-only words that iOS rejects so junk never enters Lexicon-en.
        result["en"][word] = spelling
    for word, rank in ranks["pt_br"].items():
        spelling, share = portuguese.get(word, word), shares.get(word, 0)
        is_name = share >= NAME_SHARE and word not in ORDINARY
        if word in reviewed:
            spelling = word
        elif word in result["en"] and (
                spelling is None or (is_name and word not in english) or (spelling != word and not share)
                or (share and 2 * ranks["en"][word] < rank)):
            continue  # The English list has these: “Management”, “Artie”, “Everything”.
        elif is_name:
            spelling = word.capitalize()
        elif spelling is None and (word not in spoken["pt_br"] or word not in sources["web"]):
            continue  # Misspellings such as “simplismente” and the nicknames of subtitle writers.
        elif spelling not in (None, word):
            # iOS takes this for a name only. The news decides, if it has the word: “safáris” is none.
            if len(word) < 4:
                spelling = None
            elif word in ORDINARY or (word in sources["news"] and share < 75):
                spelling = word
        result["pt_br"][word] = spelling
    return result


def lexicon(language, found, spelling, vulgar):
    """Group words by first letter and by the power of two at or below their frequency rank."""
    ordered = sorted(spelling, key=lambda word: -found[word])
    ranks = {CONTRACTIONS.get(word, word) if language == "en" else word: rank for rank, word in enumerate(ordered, 1)}
    spelling = {**spelling, **{word.lower(): word for word in CAPITALIZED[language].split()}}
    for word in CAPITALIZED[language].split():
        ranks.setdefault(word.lower(), EVERYDAY_RANK)
    reviewed = {word: word for word in CONTRACTIONS.values() if word in ranks}
    for names, rank in ((terms("Reviewed-pt_br") if language == "pt_br" else [], NAME_RANK), (JOINED[language].split(), JOINED_RANK),
                        (terms(f"Everyday-{language}"), EVERYDAY_RANK),
                        (" ".join((SHARED, SHORTHAND[language], RARER_JOINED[language])).split(), EVERYDAY_RANK),
                        (NAMES[language].split(), NAME_RANK)):
        for term in names:
            word = term.lower()
            ranks[word] = min(ranks.get(word, rank), rank)
            reviewed[word] = term
    if language == "pt_br":
        for term in PROTECTED_SHORTHAND:
            word = term.lower()
            ranks[word] = min(ranks.get(word, EVERYDAY_RANK), EVERYDAY_RANK)
            reviewed.pop(word, None)
            spelling[word] = None
    lines = {}
    for word, rank in sorted(ranks.items(), key=lambda item: item[1]):
        # A capital key marks spellings reviewed here. A question mark follows the key of words that are never offered.
        letter, octave = fold(word)[0], min(rank.bit_length() - 1, LAST_OCTAVE)
        written = reviewed.get(word) or spelling[word]
        lines.setdefault(f"{letter.upper() if word in reviewed else letter}{octave:x}{' ' if written else '?'}", []).append(written or word)
    for word in vulgar:
        lines.setdefault(fold(word)[0].upper() + "f ", []).append(word)
    print(language, len(ranks), "words,", len(lines), "lines")
    return "".join(f"{key}{' '.join(words)}\n" for key, words in sorted(lines.items()))


def completion_pairs():
    rows = []
    for language in ("pt", "en"):
        source = SCRIPTS / f"CompletionPhrases-{language}.txt"
        counts = Counter()
        for line in sorted(set(normalize("NFC", source.read_text(encoding="utf-8").lower()).splitlines())):
            words = line.split()
            if len(words) < 2 or not all(word.isalpha() for word in words):
                raise ValueError(f"Expected a phrase of letters in {source.name}")
            counts.update(set(zip(words, words[1:])))
        for (previous, word), count in sorted(counts.items()):
            if count >= 3:
                rows.append(f"{language} {previous} {word} {count}")
    table = "\n".join(rows)
    size = len(table.encode("utf-8"))
    output = SCRIPTS.parent / "Sources/SussurroCore/IOS/KeyboardCompletionPairs.swift"
    output.write_text(f'''// Generated by Scripts/generate_glide_words.py --completion-pairs. {len(rows)} pairs, {size} UTF-8 bytes.
enum KeyboardCompletionPairs {{
    static let data = """
{table}
"""
}}
''', encoding="utf-8")
    print(f"{len(rows)} pairs, {size} UTF-8 bytes")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--completion-pairs", action="store_true")
    mode.add_argument("--candidates", type=Path, metavar="FOLDER")
    options = parser.parse_args()
    if options.completion_pairs:
        return completion_pairs()
    with ThreadPoolExecutor() as pool:
        sources = {name: READERS.get(name, read_subtitles)(data) for name, data in zip(SOURCES, pool.map(download, SOURCES))}
    found, spoken, vulgar = candidates(sources)
    shares = sources["capitals"]
    if options.candidates:
        # The news already tells the names apart, unless English has the same word.
        words = {"pt": [word for word in found["pt_br"] if word in found["en"] or shares.get(word, 0) < NAME_SHARE], "en": found["en"]}
        for name in words:
            (options.candidates / f"{name}.txt").write_text("\n".join(sorted(words[name])) + "\n", encoding="utf-8")
        return
    spelling = spellings(found, spoken, sources)
    # Finish both languages before replacing a checked-in list.
    files = {language: lexicon(language, found[language], spelling[language], vulgar[language]) for language in OUTPUTS}
    for language, content in files.items():
        (OUTPUT / f"Lexicon-{language}.txt").write_text(content, encoding="utf-8")


if __name__ == "__main__":
    main()
