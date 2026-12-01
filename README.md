# Zonemaster Engine

## Purpose

This repository holds one of the components of the Zonemaster product. For an
overview of the Zonemaster software, please see the [Zonemaster main repository].

This component is the Engine, the core testing framework used to perform the
complete suite of Zonemaster's DNS tests. It provides all the code required to
run tests on domain names, specifically their associated DNS zones.

## Prerequisites

For supported processor architectures, operating systems and Perl versions see
[prerequisites] document.

## Installation

Installation instructions for Zonemaster-Engine is provided in the
[installation] document.

## Configuration

Zonemaster-Engine does not require any additional configuration to run with its
default settings. Its behavior can be customized through [profiles].

## Docker

Zonemaster-CLI is available on [Docker Hub], and can be conveniently downloaded
and run without any installation. See [USING] Zonemaster-CLI for how to run
Zonemaster-CLI on Docker.

To build your own Docker image, see the [Docker Image Creation] documentation.

## Technical documentation

For the current release of Zonemaster-Engine, refer to these documents:

 * [Zonemaster::Engine] for information about the main Perl API.
 * [Zonemaster-Engine] for the complete distribution documentation.

## Contributing

For issue reporting and contributions to code or documentation, refer to
[Contributing to Zonemaster Engine].

For contributing translations, refer to [Translating Engine, CLI and Backend].

## CI artifact

A tarball (`Zonemaster-Engine-<version>.tar.gz`) is built and uploaded as a GitHub Actions artifact on every push and pull request. This artifact can be useful for release testing and PR review.
To download it:
1. Go to the [Actions tab](https://github.com/zonemaster/zonemaster-engine/actions) of the repository.
2. Select a workflow run (e.g. for a specific PR or branch).
3. Scroll to the bottom of the run summary to the **Artifacts** section.
4. Download the artifact named `Zonemaster-Engine-<version>-<short_sha>`.
The artifact name includes the module version and the first 7 characters of the commit SHA.

## Contact

For questions, discussions and contact information, refer to [Contact and
mailing lists].

## License

This is free software under a 2-clause BSD license. The full text of the license can
be found in the [LICENSE](LICENSE) file included in this repository.


[Contact and mailing lists]:                      https://github.com/zonemaster/zonemaster/blob/master/docs/contact-and-mailing-lists.md
[Contributing to Zonemaster Engine]:              CONTRIBUTING.md
[Docker Hub]:                                     https://hub.docker.com/u/zonemaster
[Docker Image Creation]:                          https://github.com/zonemaster/zonemaster/blob/master/docs/internal/maintenance/ReleaseProcess-create-docker-image.md
[Installation]:                                   https://doc.zonemaster.net/latest/installation/zonemaster-engine.html
[Prerequisites]:                                  https://doc.zonemaster.net/latest/installation/prerequisites.html
[Profiles]:                                       https://metacpan.org/pod/Zonemaster::Engine::Profile
[Translating Engine, CLI and Backend]:            https://doc.zonemaster.net/latest/translation/Translating-Engine-CLI-Backend.html
[USING]:                                          https://doc.zonemaster.net/latest/using/cli.html
[Zonemaster-Engine]:                              https://metacpan.org/dist/Zonemaster-Engine
[Zonemaster::Engine]:                             https://metacpan.org/pod/Zonemaster::Engine
[Zonemaster main repository]:                     https://github.com/zonemaster/zonemaster



