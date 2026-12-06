// Public destinations only. An Apple-processed build is not an installation link.
export const macReleaseVersion='0.10.0';

export const betaChannels=Object.freeze({
 testflightUrl:'https://testflight.apple.com/join/b5vYwr4Z',
 appStoreUrl:'https://apps.apple.com/app/leafhour/id6828101923',
 macDownloadUrl:'https://github.com/getyak/leafhour/releases/download/macos-v'+macReleaseVersion+'/Leafhour.dmg',
 localSetupUrl:'https://github.com/getyak/leafhour#running-locally',
 supportEmail:'support@leafhour.com'
});

export function publicTestFlightUrl(value){
 return typeof value==='string'&&/^https:\/\/testflight\.apple\.com\/join\/[A-Za-z0-9]{6,32}$/.test(value)?value:null;
}
