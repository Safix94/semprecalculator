// Beschrijving van alle endpoints van de agent read API.
// Deze lijst is de enige bron voor: GET /v1 (de handleiding voor de agent),
// de scope per route, de toegestane queryparameters en de veldcontrole in de
// tests. Een veld dat hier niet staat, mag niet in een antwoord zitten.

export type Scope =
  | 'overzicht'
  | 'aanvragen'
  | 'offertes'
  | 'leveranciers'
  | 'prijzen'
  | 'catalogus'
  | 'berichten'
  | 'bijlagen';

export interface ParamDoc {
  naam: string;
  uitleg: string;
}

export interface EndpointDoc {
  id: string;
  pad: string;
  scope: Scope | null;
  uitleg: string;
  parameters: ParamDoc[];
  /** Toegestane velden als padnotatie; `[]` = element van een lijst, `.*` = vrije inhoud eronder. */
  velden: string[];
}

const LIJST_PARAMS: ParamDoc[] = [
  { naam: 'limit', uitleg: 'Aantal resultaten, 1 tot 100 (standaard 25).' },
  { naam: 'cursor', uitleg: 'Waarde van volgende_cursor uit het vorige antwoord, om verder te bladeren.' },
];
const SINDS: ParamDoc = { naam: 'sinds', uitleg: 'Alleen vanaf deze datum of dit tijdstip (ISO 8601, bv. 2026-11-01).' };
const LIJST_VELDEN = ['heeft_meer', 'volgende_cursor'];

const AANVRAAG_LIJST_VELDEN = [
  'id', 'code', 'klant', 'producttype', 'model', 'materiaal', 'aantal', 'status', 'aangemaakt_op',
  'verstuurd_op', 'verwijderd_op', 'aantal_uitnodigingen', 'aantal_offertes', 'aantal_bijlagen',
];

export const ENDPOINTS: EndpointDoc[] = [
  {
    id: 'beschrijving',
    pad: '/v1',
    scope: null,
    uitleg: 'Deze beschrijving van alle endpoints, parameters en velden.',
    parameters: [],
    velden: ['api', 'versie', 'basis', 'authenticatie', 'regels.*', 'jouw_scopes[]', 'endpoints[].*'],
  },
  {
    id: 'overzicht',
    pad: '/v1/overzicht',
    scope: 'overzicht',
    uitleg: 'Stand van zaken: aanvragen per status, recente offertes en uitnodigingen die nog op antwoord wachten.',
    parameters: [],
    velden: [
      'aanvragen_per_status.*', 'aanvragen_totaal', 'aanvragen_laatste_30_dagen', 'offertes_laatste_7_dagen',
      'offertes_laatste_30_dagen', 'uitnodigingen_wachtend', 'leveranciers_actief', 'gegenereerd_op',
    ],
  },
  {
    id: 'aanvragen',
    pad: '/v1/aanvragen',
    scope: 'aanvragen',
    uitleg: 'Lijst van prijsaanvragen (RFQ), nieuwste eerst.',
    parameters: [
      ...LIJST_PARAMS,
      SINDS,
      { naam: 'status', uitleg: 'draft, sent_to_pricing, sent_to_supplier, waiting_for_technical_drawing, quotes_received of closed.' },
      { naam: 'producttype', uitleg: 'Exacte naam van het producttype, bv. Tables.' },
      { naam: 'inclusief_verwijderd', uitleg: 'true om ook verwijderde aanvragen te tonen (standaard niet).' },
    ],
    velden: [...LIJST_VELDEN, ...AANVRAAG_LIJST_VELDEN.map((v) => `items[].${v}`)],
  },
  {
    id: 'aanvraag',
    pad: '/v1/aanvragen/{id of RFQ-code}',
    scope: 'aanvragen',
    uitleg: 'Alle details van één aanvraag, met de uitnodigingen per leverancier. Zoek op volledige id of op RFQ-code (bv. RFQ-1A2B3C4D).',
    parameters: [],
    velden: [
      ...AANVRAAG_LIJST_VELDEN.filter((v) => v !== 'aantal_uitnodigingen'),
      'materiaal_id', 'afwerking', 'aantal_berichten',
      'afmetingen_cm.lengte', 'afmetingen_cm.breedte', 'afmetingen_cm.hoogte', 'afmetingen_cm.dikte', 'afmetingen_cm.vorm',
      'tafelblad.materiaal', 'tafelblad.materiaal_id', 'tafelblad.afwerking',
      'tafelvoet.materiaal', 'tafelvoet.materiaal_id', 'tafelvoet.afwerking',
      'afwerking_top', 'afwerking_rand', 'afwerking_kleur', 'gebruiksomgeving', 'vlekstop',
      'eigen_stof', 'eigen_stof.id', 'eigen_stof.naam',
      'uitnodigingen[].leverancier_id', 'uitnodigingen[].leverancier', 'uitnodigingen[].deel', 'uitnodigingen[].status',
      'uitnodigingen[].uitgenodigd_op', 'uitnodigingen[].vervalt_op', 'uitnodigingen[].laatst_geopend_op',
      'uitnodigingen[].beantwoord_op', 'uitnodigingen[].ingetrokken_op',
      'vrije_tekst_onbetrouwbaar.notities',
    ],
  },
  {
    id: 'offertes',
    pad: '/v1/offertes',
    scope: 'offertes',
    uitleg: 'Offertes van leveranciers met inkoopprijs, volledige prijsberekening en verkoopprijs, nieuwste eerst.',
    parameters: [
      ...LIJST_PARAMS,
      SINDS,
      { naam: 'aanvraag', uitleg: 'Alleen offertes voor deze aanvraag (id of RFQ-code).' },
      { naam: 'leverancier', uitleg: 'Alleen offertes van deze leverancier (id).' },
    ],
    velden: [
      ...LIJST_VELDEN,
      ...[
        'id', 'aanvraag_id', 'aanvraag_code', 'leverancier_id', 'leverancier', 'ingediend_op', 'levertijd_dagen',
        'berekeningswijze', 'formuleversie',
        'inkoop.prijs_leverancier', 'inkoop.munt_leverancier', 'inkoop.wisselkoers_per_eur',
        'inkoop.wisselkoers_idr_per_eur', 'inkoop.omgerekend_op', 'inkoop.basisprijs_eur',
        'volume_m3', 'oppervlakte_m2', 'stof', 'stof.meters', 'stof.prijs_per_meter_eur', 'stof.kost_eur',
        'berekening.product_na_marge_eur', 'berekening.transportkost_eur', 'berekening.verzendkost_eur',
        'berekening.kost_incl_transport_eur', 'berekening.transport_aangepaste_basisprijs_eur',
        'berekening.retail_factor', 'berekening.truck_factor',
        'berekening_details.*', 'verkoopprijs', 'munt', 'vrije_tekst_onbetrouwbaar.opmerking_leverancier',
      ].map((v) => `items[].${v}`),
    ],
  },
  {
    id: 'wachten',
    pad: '/v1/wachten-op-leverancier',
    scope: 'aanvragen',
    uitleg: 'Openstaande uitnodigingen: leveranciers die nog moeten antwoorden.',
    parameters: [...LIJST_PARAMS],
    velden: [
      ...LIJST_VELDEN,
      ...[
        'uitnodiging_id', 'aanvraag_id', 'aanvraag_code', 'leverancier_id', 'leverancier', 'deel', 'uitgenodigd_op',
        'vervalt_op', 'laatst_geopend_op', 'dagen_wachtend',
      ].map((v) => `items[].${v}`),
    ],
  },
  {
    id: 'leveranciers',
    pad: '/v1/leveranciers',
    scope: 'leveranciers',
    uitleg: 'Leveranciers met contact, materialen, prijsprofiel en hoe vlot ze antwoorden.',
    parameters: [
      ...LIJST_PARAMS,
      { naam: 'sinds', uitleg: 'Telt de statistiek alleen vanaf deze datum (ISO 8601).' },
      { naam: 'alleen_actief', uitleg: 'true om alleen actieve leveranciers te tonen.' },
    ],
    velden: [
      ...LIJST_VELDEN,
      ...[
        'id', 'naam', 'email', 'extra_emails[]', 'actief', 'materialen[]', 'gekoppelde_materialen[]', 'taal',
        'offertemunt', 'aangemaakt_op',
        'prijsprofiel', 'prijsprofiel.transportwijze', 'prijsprofiel.formuleversie', 'prijsprofiel.containerprijs_eur',
        'prijsprofiel.containervolume_m3', 'prijsprofiel.productmarge_factor', 'prijsprofiel.retail_factor',
        'prijsprofiel.truck_factor', 'prijsprofiel.bijgewerkt_op',
        'statistiek.uitnodigingen', 'statistiek.antwoorden', 'statistiek.mediaan_antwoordtijd_dagen',
        'statistiek.laatste_antwoord_op', 'statistiek.sinds',
      ].map((v) => `items[].${v}`),
    ],
  },
  {
    id: 'prijzen',
    pad: '/v1/prijzen',
    scope: 'prijzen',
    uitleg: 'Prijsinstellingen: algemene factoren en wisselkoersen, prijsprofiel per leverancier, blauwsteentarieven, eigen stoffen en afwerkingspercentages.',
    parameters: [],
    velden: [
      'algemeen.containerprijs_eur', 'algemeen.containervolume_m3', 'algemeen.productmarge_factor',
      'algemeen.verzendmarge_factor', 'algemeen.usd_per_eur', 'algemeen.idr_per_eur', 'algemeen.bijgewerkt_op',
      ...[
        'leverancier_id', 'leverancier', 'transportwijze', 'formuleversie', 'containerprijs_eur', 'containervolume_m3',
        'productmarge_factor', 'retail_factor', 'truck_factor', 'bijgewerkt_op',
      ].map((v) => `leveranciersprofielen[].${v}`),
      ...[
        'id', 'leverancier_id', 'leverancier', 'materiaal_id', 'materiaal', 'vorm', 'dikte_cm', 'oppervlakte',
        'basisprijs_per_m2_eur', 'korting_pct', 'nettoprijs_per_m2_eur', 'ondersteund', 'reden_niet_ondersteund',
        'bijgewerkt_op',
      ].map((v) => `blauwsteen_tarieven[].${v}`),
      'eigen_stoffen[].id', 'eigen_stoffen[].naam', 'eigen_stoffen[].prijs_per_meter_eur', 'eigen_stoffen[].actief',
      'afwerkingspercentages[].id', 'afwerkingspercentages[].naam', 'afwerkingspercentages[].afkorting',
      'afwerkingspercentages[].formulepercentage',
    ],
  },
  {
    id: 'catalogus',
    pad: '/v1/catalogus',
    scope: 'catalogus',
    uitleg: 'Materialen met afwerkingen, producttypes en leveranciers; producttypes; afwerkingsopties; eigen stoffen.',
    parameters: [],
    velden: [
      ...[
        'id', 'naam', 'actief', 'afwerkingen[]', 'afwerkingen_top[]', 'afwerkingen_rand[]', 'afwerkingen_kleur[]',
        'producttypes[]', 'leveranciers[]',
      ].map((v) => `materialen[].${v}`),
      'producttypes[].id', 'producttypes[].naam', 'producttypes[].volgorde', 'producttypes[].detailvelden.*',
      ...['id', 'naam', 'afkorting', 'actief', 'volgorde', 'formulepercentage'].map((v) => `afwerkingsopties[].${v}`),
      'eigen_stoffen[].id', 'eigen_stoffen[].naam', 'eigen_stoffen[].actief',
    ],
  },
  {
    id: 'berichten',
    pad: '/v1/berichten',
    scope: 'berichten',
    uitleg: 'Berichten bij aanvragen: de draad met leveranciers en de interne chat van Sempre, nieuwste eerst.',
    parameters: [
      ...LIJST_PARAMS,
      SINDS,
      { naam: 'aanvraag', uitleg: 'Alleen berichten bij deze aanvraag (id of RFQ-code).' },
      { naam: 'soort', uitleg: 'leverancier of intern.' },
    ],
    velden: [
      ...LIJST_VELDEN,
      ...[
        'id', 'soort', 'aanvraag_id', 'aanvraag_code', 'leverancier_id', 'leverancier', 'auteur_type', 'auteur_email',
        'aangemaakt_op', 'vrije_tekst_onbetrouwbaar.tekst',
      ].map((v) => `items[].${v}`),
    ],
  },
  {
    id: 'bijlagen',
    pad: '/v1/bijlagen',
    scope: 'bijlagen',
    uitleg: 'Bijlagen bij aanvragen (tekeningen, foto\'s), nieuwste eerst.',
    parameters: [
      ...LIJST_PARAMS,
      SINDS,
      { naam: 'aanvraag', uitleg: 'Alleen bijlagen bij deze aanvraag (id of RFQ-code).' },
    ],
    velden: [
      ...LIJST_VELDEN,
      ...['id', 'aanvraag_id', 'aanvraag_code', 'type', 'aangemaakt_op', 'vrije_tekst_onbetrouwbaar.bestandsnaam'].map(
        (v) => `items[].${v}`,
      ),
    ],
  },
  {
    id: 'bijlage_download',
    pad: '/v1/bijlagen/{id}/download',
    scope: 'bijlagen',
    uitleg: 'Tijdelijke downloadlink (5 minuten geldig) voor één bijlage.',
    parameters: [],
    velden: ['bijlage_id', 'type', 'download_url', 'geldig_tot'],
  },
];

export function endpointById(id: string): EndpointDoc {
  const e = ENDPOINTS.find((x) => x.id === id);
  if (!e) throw new Error(`unknown endpoint ${id}`);
  return e;
}
