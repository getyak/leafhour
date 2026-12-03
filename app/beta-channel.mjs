// Public destinations only. An Apple-processed build is not an installation link.
export const betaChannels=Object.freeze({
 testflightUrl:'https://testflight.apple.com/join/b5vYwr4Z',
 appStoreUrl:'https://apps.apple.com/app/leafhour/id6828101923',
 macBuildUrl:'https://github.com/getyak/leafhour/tree/main/apps/macos#build-and-run',
 localSetupUrl:'https://github.com/getyak/leafhour#running-locally',
 supportEmail:'support@leafhour.com'
});

export function publicTestFlightUrl(value){
 return typeof value==='string'&&/^https:\/\/testflight\.apple\.com\/join\/[A-Za-z0-9]{6,32}$/.test(value)?value:null;
}
