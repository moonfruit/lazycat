all: app.lpk

.PHONY: all update clean install uninstall
app.lpk: lzc-build.yml lzc-manifest.yml package.yml lzc-icon.png build.sh dist/caddy/Caddyfile dist/caddy/init.sh dist/caddy/admin/index.html
	lzc-cli project build -o app.lpk

update:
	./update.sh

clean:
	rm -rf out app.lpk

install: app.lpk
	lzc-cli app install app.lpk

uninstall:
	lzc-cli app uninstall "$$(yq -er '.package' package.yml)"
