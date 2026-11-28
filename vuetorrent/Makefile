DIST := $(shell fd -tf . dist)

all: app.lpk

app.lpk: package.yml lzc-* $(DIST)
	lzc-cli project build -o app.lpk

clean:
	rm -f app.lpk

install: app.lpk
	lzc-cli app install app.lpk

uninstall:
	lzc-cli app uninstall `yq .package package.yml`

update:
	@./update.sh
