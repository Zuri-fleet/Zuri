// Zuri settings. The key below is the public (publishable) key, safe to ship in a web app because
// every table is protected by row level security (see supabase_zuri.sql).
// Uses the same Supabase project as GearLink so one Google sign-in and one admin list work for both apps.
// To use a separate project, replace url and key with that project's values.
window.ZURI={
  url:"https://ndzjhphucfqkpccrbpwq.supabase.co",
  key:"sb_publishable_z1bChHsD8xP4ZzCea_NfEA_158KRG5v",
  google:true,
  wa:""   // your WhatsApp number, international format, no + or spaces, e.g. "256700000000"
};
