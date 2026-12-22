(() => {
    if (window.top !== window || typeof AlumniPassBridge === 'undefined') return;
    const path = '/api/secure/query/apicall/genCampusAccessQr';

    function isCampusPass(url) {
        if (!url) return false;
        try {
            const address = new URL(url, location.href);
            return address.origin === location.origin && address.pathname === path;
        } catch (error) {
            return false;
        }
    }

    function postPass(data) {
        if (data && typeof data.alumniId === 'string' &&
            typeof data.accessDate === 'string' && typeof data.qrCode === 'string') {
            AlumniPassBridge.postMessage(JSON.stringify({
                alumniId: data.alumniId,
                accessDate: data.accessDate,
                qrCode: data.qrCode
            }));
        }
    }

    // Observe the response from the portal's own Campus Access QR Code button.
    const fetch = window.fetch;
    window.fetch = function (...args) {
        const pending = fetch.apply(this, args);
        if (isCampusPass(args[0]?.url ?? args[0])) {
            pending.then(response => {
                if (response.ok && isCampusPass(response.url)) {
                    return response.clone().json().then(postPass);
                }
            }).catch(() => {});
        }
        return pending;
    };

    const open = XMLHttpRequest.prototype.open;
    XMLHttpRequest.prototype.open = function (method, url, ...args) {
        const result = open.call(this, method, url, ...args);
        if (isCampusPass(url)) {
            this.addEventListener('load', () => {
                if (this.status !== 200 || !isCampusPass(this.responseURL)) return;
                try {
                    const data = this.responseType === 'json' ? this.response : JSON.parse(this.responseText);
                    postPass(data);
                } catch (error) {
                    // The portal handles its own errors.
                }
            }, {once: true});
        }
        return result;
    };
})();
