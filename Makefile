.PHONY: compile clean docs test rel run grpc
.PHONY: docker-build docker-docs docker-test docker-run

grpc_services_directory=src/grpc/autogen

OS := $(shell uname -s)

## https://www.gnu.org/software/make/manual/html_node/Syntax-of-Functions.html#Syntax-of-Functions
## for example of join on comma
null  :=
space := $(null) #
comma := ,
comma-join-fn = $(subst $(space),$(comma),$(1))

ALL_TEST_FILES = $(notdir $(wildcard test/*_SUITE.erl))

ifeq ($(OS), Darwin)
	LORA_TEST_FILES = $(notdir $(wildcard test/*lorawan*SUITE.erl))
	TEST_SUITES = $(call comma-join-fn,$(filter-out $(LORA_TEST_FILES),$(ALL_TEST_FILES)))
else
	TEST_SUITES = $(call comma-join-fn,$(ALL_TEST_FILES))
endif

REBAR=./rebar3

# The erlang_v8 dependency ships a prebuilt x86-64 `priv/erlang_v8` binary, so
# only an amd64 image can run custom decoders. On an arm64 host (Apple Silicon)
# the native build works except for the V8 decoder tests, and an emulated
# amd64 build does not help under Rosetta: OTP 24's JIT segfaults there and
# has no flag to turn it off. Set DOCKER_PLATFORM=linux/amd64 only on a host
# that emulates amd64 with QEMU (or is amd64).
DOCKER_PLATFORM ?=
DOCKER_PLATFORM_FLAG = $(if $(DOCKER_PLATFORM),--platform=$(DOCKER_PLATFORM))

compile: | $(grpc_services_directory)
	BUILD_WITHOUT_QUIC=1 $(REBAR) compile
	$(REBAR) format

clean:
	git clean -dXfffffffffff

docs:
	@which plantuml || (echo "Run: apt-get install plantuml"; false)
	(cd docs/ && plantuml -tsvg *.plantuml)
	(cd docs/ && plantuml -tpng *.plantuml)

test: | $(grpc_services_directory)
	$(REBAR) fmt --verbose --check rebar.config
	$(REBAR) fmt --verbose --check "{src,include,test}/**/*.{hrl,erl,app.src}" --exclude-files "src/grpc/autogen/**/*"
	$(REBAR) fmt --verbose --check "config/{test,sys}.{config,config.src}"
	$(REBAR) xref
	$(REBAR) eunit
	$(REBAR) ct --readable=true --suite=$(TEST_SUITES)
	$(REBAR) dialyzer

rel: | $(grpc_services_directory)
	$(REBAR) release

run: | $(grpc_services_directory)
	_build/default/rel/router/bin/router foreground

docker-build:
	docker build $(DOCKER_PLATFORM_FLAG) --target runner --force-rm -t ghcr.io/helium/router:local .

docker-docs:
	docker build -f Dockerfile-docs -t router-docs .
	docker run --rm -it -v "$(shell pwd):/opt/router" router-docs

docker-test:
	docker build $(DOCKER_PLATFORM_FLAG) --target test --force-rm -t ghcr.io/helium/router:test .
	docker run $(DOCKER_PLATFORM_FLAG) --rm -it --init --name=helium_router_test ghcr.io/helium/router:test make test

docker-run: 
	docker run $(DOCKER_PLATFORM_FLAG) --rm -it --init --env-file=.env --network=host --volume=data:/var/data --name=helium_router ghcr.io/helium/router:local

docker-exec: 
	docker exec -it helium_router _build/default/rel/router/bin/router remote_console

grpc:
	REBAR_CONFIG="config/grpc_gen.config" $(REBAR) grpc gen

$(grpc_services_directory): config/grpc_gen.config
	@echo "grpc service directory $(directory) does not exist, generating services"
	$(REBAR) get-deps
	$(MAKE) grpc

# Pass all unknown targets straight to rebar3 (e.g. `make dialyzer`)
%:
	$(REBAR) $@
