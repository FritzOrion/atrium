import { verifyAuthenticationResponse, verifyRegistrationResponse } from '@simplewebauthn/server'
import { cose, decodeAttestationObject, isoBase64URL } from '@simplewebauthn/server/helpers'
import type { MadePasskey, UsedPasskey } from './request.ts'

// The two moments with a passkey: Apple's sheet made one, or signed with it. The library checks what the sheet gave, and says
// no by throwing errors that quote it, so they stop here.

export type Passkey = { id: string; publicKey: string }

/** What both checks expect: the text the device showed the sheet, this host, and an owner who was recognized. */
const expected = (challenge: string, host: string) =>
  ({ expectedChallenge: challenge, expectedOrigin: `https://${host}`, expectedRPID: host, requireUserVerification: true })

/** The passkey that a device just made for this host, or null if it isn't one. */
export async function newPasskey({ id, clientData, attestation }: MadePasskey, challenge: string, host: string): Promise<Passkey | null> {
  try {
    // Atrium asks for no attestation, which would say who made the device. Refusing one keeps the library from reading
    // certificates that a stranger sent.
    if (decodeAttestationObject(isoBase64URL.toBuffer(attestation)).get('fmt') !== 'none') return null
    const { registrationInfo } = await verifyRegistrationResponse({
      ...expected(challenge, host),
      supportedAlgorithmIDs: [cose.COSEALG.ES256],
      response: { id, rawId: id, type: 'public-key', clientExtensionResults: {}, response: { clientDataJSON: clientData, attestationObject: attestation } },
    })
    const made = registrationInfo?.credential
    return made?.id === id ? { id, publicKey: isoBase64URL.fromBuffer(made.publicKey) } : null
  } catch {
    return null
  }
}

/** Whether the owner's passkey signed this challenge on this host. */
export async function isSignedBy(passkey: Passkey, used: UsedPasskey, challenge: string, host: string): Promise<boolean> {
  const { id, clientData, authenticatorData, signature } = used
  if (id !== passkey.id) return false
  try {
    const { verified } = await verifyAuthenticationResponse({
      ...expected(challenge, host),
      // Passkeys that sync between devices don't count their uses.
      credential: { id, publicKey: isoBase64URL.toBuffer(passkey.publicKey), counter: 0 },
      response: { id, rawId: id, type: 'public-key', clientExtensionResults: {}, response: { clientDataJSON: clientData, authenticatorData, signature } },
    })
    return verified
  } catch {
    return false
  }
}
