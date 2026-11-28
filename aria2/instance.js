(async function () {
    'use strict';
    const response = await fetch('/instance.json', { mode: 'same-origin', cache: 'no-store', redirect: 'error' });
    if (!response.ok) throw new Error('Instance settings unavailable');
    const { secret } = await response.json();
    if (!/^[a-f0-9]{64}$/.test(secret)) throw new Error('Invalid instance settings');

    const endpoint = new URL('/jsonrpc', window.location.href);
    endpoint.protocol = endpoint.protocol === 'https:' ? 'wss:' : 'ws:';
    angular.module('ariaNg').config(['ariaNgDefaultOptions', 'localStorageServiceProvider', '$provide',
        function (defaults, storage, provide) {
            storage.setPrefix('AriaNg.LazyCat');
            Object.assign(defaults, {
                protocol: endpoint.protocol.slice(0, -1),
                rpcHost: endpoint.hostname,
                rpcPort: endpoint.port || (endpoint.protocol === 'wss:' ? '443' : '80'),
                rpcInterface: 'jsonrpc'
            });
            // Keep the instance token in memory, scoped to this exact RPC URL.
            provide.decorator('ariaNgSettingService', ['$delegate', function (settings) {
                const getSecret = settings.getCurrentRpcSecret.bind(settings);
                settings.getCurrentRpcSecret = function () {
                    return new URL(settings.getCurrentRpcUrl()).href === endpoint.href ? secret : getSecret();
                };
                return settings;
            }]);
        }]);
    angular.bootstrap(document, ['ariaNg']);
})().catch(function () {
    document.body.textContent = '无法读取此实例的连接配置，请重新打开 AriaNg。';
});
