export const AGENT_TRACE_DISCLOSURE='2026-12-04-langfuse-content-v1';
// Shared by the consent dialog and its non-interrupting recovery affordances.
export const PRIVACY_REVISION='2026-11-10';
export const VOLCENGINE_SPEECH_DISCLOSURE='2026-12-03-volcengine-speech';
export const currentConsentRefusal=value=>value?.code==='ai_consent_required'&&value.revision===PRIVACY_REVISION&&['readingAI','speech','transcription'].includes(value.scope);
