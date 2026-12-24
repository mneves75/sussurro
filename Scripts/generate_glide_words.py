"""Regenerate the CC BY-SA 4.0 swipe and completion word lists. See THIRD_PARTY_NOTICES.md."""
import re
from hashlib import sha256
from itertools import islice
from pathlib import Path
from unicodedata import normalize
from urllib.request import urlopen

REVISION = "525f9b560de45753a5ea01069454e72e9aa541c6"
SOURCES = {
    "pt_br": "a61d6f2ede97c5daad5fb3907b72a228f0aff12668be6d24da590d20804fa611",
    "en": "5351ff405b1126ef555791dd4d9798a48e3e9a501a9fc481a9da957752cfb458",
}
SCRIPTS = Path(__file__).resolve().parent
OUTPUT = SCRIPTS.parent / "ios" / "SussurroKeyboard"
LIMIT = 30_000
# Everyday terms rank at least this high, because film subtitles rarely mention invoices.
EVERYDAY_RANK = 3_000
# Names rank low, so “julia” is not forced into “Júlia”.
NAME_RANK = 20_000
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
        ain didn doesn haven isn wouldn""",
    "en": """aii aint ajob allright alot areyou atleast butyou childrens couid didnt doa doesnt dont doyou everytime eveything eveyone faii fiind
        fiirst forthat forthe forthis foryou foryour goingto gruntlng happend havent iast iaw ieast iearn ieft iet ifhe ifwe ifyou iife iike
        iittle iive ijust infront ionger iong iook iot iou iove isnt itjust itwas knowwhat ljust lmpossible lnspector nder noa noone notjust
        ofa ofcourse ofher ofhere ofhis ofit ofthat ofthe ofthem ofthis ofyou ofyour oome orry overthere probst rong sory srjanapala subxpacio
        thankyou thatyou theyre thinkyou tlhe toyou untill upto wantto whatyou wory wouid yeogu youll youre yourfather yourjob youve yöu yöur
        ake ang evey hae hou hye lik lok mouch noi noo oan ood oot tha ther thi ust yaah""",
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
    API APIs URL HTML DNS GPT NFT NFTs USB GPS NBA NFL NSA CNN MTV IRS NGO EMT MMA UFC CPR MRI OCD TSA IMF"""
SHORTHAND = {
    "pt_br": """tb tbm tbem pq pqê prq oq oque rs rsrs kkk hj qm qq qnd qdo qto qnt qts qlqr nd nda td tds tdo tda bj bjo bjos bjao abç abçs att
        mt mta mto mts mn msm msma sv tp tlg tmj kd jg nn vlw vlws flw flws fmz obg obgd obgda pfv pfvr zapzap aff affs amnh mds sdd sdds sla
        slk slc dpois dps ngc ngm ctg cmg ctz dnv dms mlhr mlr nss pdc pdp plmdds pprt pse rlx sqn vdd vms kra cmo cnt dsclp fzr nois qro smp
        wpp zueira zoeira stalkear shippar printar coworking vei véi véio ocê pras prum pruma aee eae iae coé uai uia vish vishe vixi afe affz
        arre oxente dae daê noix tamos demorô parça parças parca mangar cerva sextou sabadou mitou mitar tranks tlgd msg msgs fdds findi findis
        finde ndd amg amgs miga migas mamis papis mozão mô namo namô niver nivers aniver bdia btarde bnoite sáb obs adm adms prof profa profas
        profs tranqui tranquis bugar bugou bugado bugada lacrar lacrou hypado shippo stalkeando printei postei deletei googlar farmar upar mlk
        mlks brigadão brigadinho simbora bóra topzera corote whats
        CPF CNPJ CNH IPVA IPTU INSS FGTS IRPF ENEM USP PUC UFRJ UFRN FGV SENAI SENAC SESI ONU EUA STF STJ STM PGR CVM BNDES IBGE IBAMA OAB
        CLT ISS IPCA COFINS CSLL CDB DANFE SAMU UBS TDAH EAD MST RG RH RJ SP BH
        iFood Nubank Itaú PicPay PagSeguro Shopee Magalu Globoplay Sebrae Selic OLX Renner""",
    "en": """ngl dms dm icymi wip pov pto eow lmk tbh idk idc istg hmu imo btw brb thx ty rn irl fr ofc fomo afk tho sus simp cringe cringey yeet finna
        periodt grats cis devs NASA DIY SSN CST GMT HIIT Maxx Lyft Venmo Publix Sephora Ulta""",
}

# These are no ordinary words, so Space adds the capital. iOS turns “rodrigues” into “Rodriguez”.
NAMES = {
    "pt_br": """Coreia Troia Crimeia Judeia Galileia Pompeia Órion DNA HIV Brasília Bahia Goiás Paraná Ceará Sergipe Alagoas Maranhão Piauí
        Rondônia Roraima Tocantins Amapá Paraíba Pernambuco Goiânia Curitiba Manaus Maceió Aracaju Cuiabá Teresina Florianópolis Floripa
        Olinda Niterói Campinas Guarulhos Sorocaba Uberlândia Uberaba Paraty Copacabana Ipanema Leblon
        Antônio Sebastião Fábio Fabiano Fabiana Márcio Márcia Sérgio Cláudio Cláudia Vinícius Otávio Benício Cauã Kauã Kauan Vitor Murilo Gael
        Ravi Enzo Davi Heitor Thiago Tiago Matheus Mateus Eduarda Eliane Cristiane Cristiano Tatiane Priscila Débora Isabela Rafaela Natália
        Letícia Jéssica Júlia Sônia Mônica Valéria Flávia Flávio Heloísa Cecília Lívia Maitê Giovana Giovanna Luana Juliana Juliano Fernanda
        Camila Vanessa Viviane Raquel Rebeca Yasmin Beatriz Larissa Aline Luciana Luciano Mariana Adriano Renan Renato Rogério Josué Duda Tião
        Rodrigues Fernandes Mendes Freitas Viana Assis Gonçalves Gomes Lopes Alves Nunes Soares Tavares Magalhães Guimarães Araújo Souza Sousa
        Siqueira Queiroz Azevedo Cavalcanti Cavalcante Peixoto Macedo Brito Fonseca Medeiros Andrade Barbosa Cardoso Teixeira Moreira Corrêa
        Duarte Borges Moraes Vasconcelos Bittencourt Figueiredo Coutinho Dantas Lacerda Menezes Nóbrega Pacheco Paiva Pimentel Sampaio Santana
        Saraiva Toledo Valadares Vargas Xavier Braga Camargo Damasceno Galvão Guedes Henriques Maciel Mattos Meireles Mello Muniz Rangel
        Rezende Resende Salles Seixas Veloso Vidal Vilela Dutra Goulart Drummond Ferreira Monteiro Melo Leandro Edson Bruna Antonella Mirella""",
    "en": "",
}
# Many of these are ordinary words too: “they march”, “500 mg”. The keyboard only offers the capital.
CAPITALIZED = {
    "pt_br": """Deus John Jesus David TV Paul Max Steve Paris Adam Nick Maria Cristo França Anna Kate Taylor China CIA Índia
        Bíblia Canadá Flórida César Brasil Hércules Dana Twitter Moscou Austrália Helena Facebook SMS CD Einstein Suíça Marina
        Páscoa Marcos DVD Napoleão Polônia Google Júpiter Moisés Atlântico Vênus Vaticano Judas Florença Apple YouTube Mercúrio
        Ártico Genebra Síria Salomão Cairo Filipinas Mediterrâneo PC Recife Nilo Islã Gales Arábia Bretanha Amazonas Augusto
        Patrícia Guiné Galileu Andrômeda Alcorão Plutão Malásia Himalaia Almeida Líbia Meca Kremlin Antártica Guilherme Croácia
        Pérsia Coliseu Angola PlayStation Vasco Microsoft SUS MEC UPA CRAS CREA ITA ONG ONGs MG POA BSB
        Ribeiro Barros Cunha Moura Nogueira""",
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

# Never suggest these. The lists keep them under octave f, so nothing replaces one that was typed.
HIDDEN = {language: re.compile(pattern) for language, pattern in {
    "pt_br": r"caralh|porras?$|porrad|merd|fod[aeiu]|fud[aeiou]|put[ao]s?$|putinh|putari|puteir|prostitut|bucet|bocet|cus?$|cuz[ao]"
             r"|cacete$|piroc|bost[ae]|cag[aou](?!e$)|mij[aeo]|vadi[ao]|vagabund|arrombad|babac|retardad|sapatao|crioul|punhet|boquet"
             r"|chup[aeo]|trep[ao]|tesao|tesud|goz[aeo]|bund(?:as?$|ao|inh|oes)|rabo$|xoxot|xot|xerec|siriric|brox[ae]|esperm|penis"
             r"|vagin|porno|orgasm|erec[ao]|masturb|estupr|escrot|cornos?$|cretin|imbecil|idiot|canalh|safad|piranh|viad(?:o|inh)"
             r"|veado|bichas?$|bichinha|sacan|bordel|cafetao|cafetoes|peit(?:os|oes|inho)|paus?$|pica$|pintos?$|aleijad|transa(?!c)"
             r"|peid|maricas?$|babaq|negao|neguinh|negrinh|bastard|anus$|c[ou]lhoes$|cabrao$|cabroes$|clitor|semen$|pentelh"
             r"|transou|otari|desgracad|nazi|suicid|pedofil|macaca|pta$|pila$",
    "en": r".*(?:fuck|shit(?!a))|motherf|bullsh|bitch|asshol|arse(?:s?$|hole)|ass(?:es)?$|(?:dumb|jack|bad|smart|kick)ass|cunt|cocks?$|cocksuck"
          r"|cock(?:ed|ing)$|dick(?:s?$|head|ie|y)|pricks?$|puss(?:y|ies)$|whor|slut|nigg|fag|dyke|bastard|tits?$|titt|boob|porn"
          r"|penis|vagin|cum$|jizz|jerk(?:s|ing|ed)?$|blowjob|handjob|wank|twat|bollock|bugger|goddam|damn|crap|piss|retard|spics?$"
          r"|chink|gook|coons?$|paki$|trann|homos?$|queer|horny|orgasm|erect|masturb|rap(?:e|ed|es|ing|ists?)$|dildo|hooker|prostitut"
          r"|nazi|semen|sperm|anal$|anus|nude|naked|sexy|skank|turd|poop|butts?$|butthole|scrotum|testicl|genital|clit|suck|hell$"
          r"|idiot|moron|suicid|molest|pa?edophil|incest|fart(?:s|ed|ing)?$|douche|merde$|boner|milf|org(?:y|ies)$|poof$|poon$|mong$"
          r"|tosser|spunk$|pubes$|threesome|shag(?:s|ged|ging)?$|sodding|humping$|hoe?s?$|honky$|wop$|japs?$|krauts?$|midgets?$|nipples?$",
}.items()}


def fold(word):
    return normalize("NFD", word).encode("ascii", "ignore").decode()


def terms(name):
    return normalize("NFC", (SCRIPTS / f"{name}.txt").read_text(encoding="utf-8")).split()


def modern(language, word):
    for old, new in REFORM[language]:
        word = old.sub(new, word)
    return word


def glide_index(language, common, hidden):
    """Group words by first and last letter for the swipe decoder.

    A lone hexadecimal digit starts the words of that frequency octave: `ho 5 hello 9 hero`.
    """
    def is_usable(word):
        keys = fold(word)
        return 2 <= len(word) <= 18 and word.isalpha() and len(keys) == len(word) and len(set(keys)) > 1

    everyday = [term.lower() for term in terms(f"Everyday-{language}")]
    if unsupported := [term for term in everyday if not is_usable(term)]:
        raise ValueError(f"Unsupported {language} terms: {unsupported}")
    # Scanning errors such as “iook” follow the same path as the real word.
    # Swipes have no apostrophe, so “dont” stays: it is the only way to swipe “don't”.
    joined = " ".join((*CONTRACTIONS.values(), JOINED["en"], RARER_JOINED["en"])).lower().replace("'", "").split()
    unlisted = hidden.union(NOISE.split(), set(UNLISTED[language].split()).difference(joined))
    ranked = [word for word in islice(filter(is_usable, common), LIMIT) if word not in unlisted]
    # Candidates keep their original ranking. Add missing everyday terms last.
    ranks = {}
    for rank, word in enumerate(ranked, 1):
        ranks.setdefault(modern(language, word), rank)
    for word in everyday:
        ranks.setdefault(word, EVERYDAY_RANK)
    buckets = {}
    for word, rank in ranks.items():
        keys = fold(word)
        octaves = buckets.setdefault(keys[0] + keys[-1], {})
        octaves.setdefault(f"{rank.bit_length() - 1:x}", []).append(word)
    print(language, len(ranks), "swipe words,", len(buckets), "endpoint pairs")
    lines = {key: " ".join(f"{octave} {' '.join(words)}" for octave, words in sorted(octaves.items())) for key, octaves in buckets.items()}
    return "".join(f"{key} {line}\n" for key, line in sorted(lines.items()))


def lexicon(language, common, hidden):
    """Group words by first letter and by the power of two at or below their frequency rank."""
    counts = {}
    for word, count in common.items():
        word = modern(language, word)
        counts[word] = counts.get(word, 0) + count
    counts = dict(sorted(counts.items(), key=lambda item: -item[1]))
    accented = {}
    for word in counts:
        accented.setdefault(fold(word), word)  # The first spelling is the most frequent one.
    unlisted = hidden.union(NOISE.split(), UNLISTED[language].split())
    ranks = {}
    for word, count in counts.items():
        keys = fold(word)
        usable = len(word) <= 18 and word.isalpha() and len(keys) == len(word) and max(word) <= "ÿ" and word not in unlisted
        if not usable or (len(word) == 1 and word not in SINGLE_LETTERS[language]):
            continue
        # Drop bare misspellings such as “nao”, but keep real pairs such as “esta” and “está”.
        if word == keys and count < 0.1 * counts[accented[keys]]:
            continue
        ranks[CONTRACTIONS.get(word, word) if language == "en" else word] = len(ranks) + 1
        if len(ranks) == LIMIT:
            break
    # iOS may know only the old spellings, and its Portuguese dictionary misses many everyday words.
    reformed = {modern(language, word) for word in common if modern(language, word) != word}
    known = reformed.union(terms("Reviewed-pt_br") if language == "pt_br" else [])
    reviewed = {word: word for word in known if word in ranks}
    reviewed.update({word: word for word in CONTRACTIONS.values()})
    capitalized = {word.lower(): word for word in CAPITALIZED[language].split()}
    for word in capitalized:
        ranks.setdefault(word, EVERYDAY_RANK)
    for names, rank in ((JOINED[language].split(), JOINED_RANK), (terms(f"Everyday-{language}"), EVERYDAY_RANK),
                        (" ".join((SHARED, SHORTHAND[language], RARER_JOINED[language])).split(), EVERYDAY_RANK),
                        (NAMES[language].split(), NAME_RANK)):
        for term in names:
            word = term.lower()
            ranks[word] = min(ranks.get(word, rank), rank)
            reviewed[word] = term
    lines = {}
    for word, rank in sorted(ranks.items(), key=lambda item: item[1]):
        # A capital key marks spellings reviewed here. The keyboard checks the others with iOS.
        letter = fold(word)[0].upper() if word in reviewed else fold(word)[0]
        lines.setdefault(f"{letter}{rank.bit_length() - 1:x}", []).append(reviewed.get(word) or capitalized.get(word, word))
    for word in filter(str.isalpha, counts):
        if word in hidden:
            lines.setdefault(fold(word)[0].upper() + "f", []).append(word)
    print(language, len(ranks), "completion words,", len(lines), "lines")
    return "".join(f"{key} {' '.join(words)}\n" for key, words in sorted(lines.items()))


def main():
    common = {}
    for language, checksum in SOURCES.items():
        url = f"https://raw.githubusercontent.com/hermitdave/FrequencyWords/{REVISION}/content/2018/{language}/{language}_50k.txt"
        with urlopen(url, timeout=40) as response:
            data = response.read()
        if sha256(data).hexdigest() != checksum:
            raise ValueError(f"Upstream checksum changed for {language}")
        common[language] = {}
        for word, count in (line.split() for line in data.decode().splitlines()):
            common[language].setdefault(normalize("NFC", word.lower()), int(count))
    # Brazilian subtitles hold English words too, and the other way around.
    hidden = {modern(language, word) for language, words in common.items() for word in words if HIDDEN[language].match(fold(word))}
    files = {}
    # Validate both languages before replacing any checked-in list.
    for language, words in common.items():
        files[f"Glide-{language}.txt"] = glide_index(language, words, hidden)
        files[f"Lexicon-{language}.txt"] = lexicon(language, words, hidden)
    for name, content in files.items():
        (OUTPUT / name).write_text(content, encoding="utf-8")


if __name__ == "__main__":
    main()
