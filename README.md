# platform-inception

A lab platform that builds itself from one [Vagrantfile](Vagrantfile): Jenkins, Consul, Vault, Nomad and Fabio on Rocky Linux 10 VMs (`bento/rockylinux-10`) under VMware. After `vagrant up` everything is code in this repository. Ansible installs the hosts, groovy scripts posted to Jenkins' script console configure Jenkins, Job DSL generates the jobs, and one generic pipeline builds any service from its own git repository into a Docker image and deploys it to Nomad, where Fabio routes it. Service configuration is YAML in a separate repository, [platform-conf](https://github.com/alexandruast/platform-conf), imported into Consul KV. Secrets live in Vault.

It runs as one sandbox VM (`vagrant up sandbox`) or as a seven-VM platform with three Jenkins instances (`vagrant up`).

## What makes it different

- **Jenkins is disposable.** [jenkins-setup.sh](jenkins-setup.sh) runs the groovy scripts listed in a scope file ([factory/.scope](factory/.scope)) through [jenkins-query.sh](jenkins-query.sh). That script fills `{{VAR}}` placeholders from the environment with `mo` and posts the result to `/scriptText`. The scripts:
  - pin the plugin set: every other plugin is disabled and uninstalled ([common/plugins-install.groovy](common/plugins-install.groovy));
  - create the admin user;
  - delete every job and view, then recreate the Job DSL seed job `system-<scope>-job-seed` ([common/jobs/job-dsl-import.groovy](common/jobs/job-dsl-import.groovy)).

  Job history and workspaces are tarred before the jobs are deleted and restored afterwards ([common/jobs-backup.groovy](common/jobs-backup.groovy), [common/jobs-restore.groovy](common/jobs-restore.groovy)). Rerunning setup and then the seed job rebuilds an instance from code.
- **The platform provisions itself.** Vagrant's shell provisioner builds only Origin-Jenkins ([extras/origin-bootstrap.sh](extras/origin-bootstrap.sh)). Origin-Jenkins provisions Factory-Jenkins and Prod-Jenkins with its `jenkins-<scope>-provision` jobs. Factory-Jenkins then provisions the Consul, Nomad and Vault servers and the compute nodes with its `ansible-target-*-provision` jobs. The same playbooks run from Vagrant, from Jenkins or by hand through [apl-wrapper.sh](apl-wrapper.sh).
- **One pipeline for every service.** Every service and image job runs [compose-service-pipeline.groovy](common/jobs/scm/compose-service-pipeline.groovy). A service repository needs no CI files: whatever it lacks (Dockerfile, docker-compose.yml, nomad-job.hcl) comes from a profile template in [builders/](builders/). The sandbox deploys unmodified upstream repositories this way: spring-guides/gs-rest-service, SonarSource/docker-sonarqube and influxdata/influxdata-docker.
- **Configuration lives in git and is served from Consul.** The [yaml-to-consul](https://github.com/alexandruast/yaml-to-consul) image imports platform-conf YAML into Consul KV under `platform/conf/` and deletes keys that are no longer declared. Pipelines read every key for the environment and the service and export each one as an upper-case environment variable ([builders/consul-to-env](builders/consul-to-env/tasks/main.yml)). A new setting is therefore one YAML line plus a template reference, never a Jenkins job parameter. Runtime state (`current_build_tag`, `current_deploy_tag`) goes to `platform/data/`, which the import leaves alone.
- **One build per commit, and the deploy is gated.** The image tag is the short commit id. The build is skipped when the tag equals the stored `current_build_tag` ([builders/compose-service-build.sh](builders/compose-service-build.sh)). The deploy plans the Nomad job first and stops if any allocation would fail. It then follows the Nomad deployment until it succeeds or fails ([builders/compose-service-deploy.sh](builders/compose-service-deploy.sh)). The `S1GENERIC` profile adds health checks and `auto_revert`.
- **Secrets are referenced by name.** A service lists Vault keys in `vault_secrets`. The pipeline reads them from `secret/operations/` with Jenkins' Vault token and exports them, so other values can reference `${KEY}` ([builders/compose-service-build-env.sh](builders/compose-service-build-env.sh)). sys-fluentd uses this to pass its Loggly token.

## Architecture

| Component | Runs on | Role |
|---|---|---|
| Jenkins | origin, factory, prod (sandbox: factory scope) | provisioning, image builds, deploys |
| Consul | server1-2 as servers, node1-2 as clients; dev agent on sandbox | KV config, service catalog, `*.service.consul` DNS (dnsmasq on every host forwards `.consul`), Vault storage |
| Vault | server1-2 on Consul storage; sandbox | secrets, the Jenkins token, an AppRole for Jenkins |
| Nomad | server1-2 as servers, node1-2 as clients with Docker; dev agent on sandbox | runs services as Docker containers |
| Fabio | Nomad job `sys-fabio` | routes `urlprefix-` tags from the Consul catalog: HTTP on 9999, TCP on 8086, UI on 9998 |
| fluentd | Nomad job `sys-fluentd` | log sink on 24224 for containers (fluentd log driver) and host syslog (rsyslog to fluent-bit); writes to file and Loggly |

How a change reaches a running service:

```mermaid
flowchart LR
  conf[platform-conf YAML] -->|consul-data-import job| kv[(Consul KV platform/conf)]
  kv -->|env vars| job[compose-service pipeline on Factory-Jenkins]
  src[service repo] -->|checkout| job
  bld[builders/ in this repo] -->|checkout| job
  vault[(Vault secret/operations)] -->|secrets, registry login| job
  job -->|docker compose build and push| reg[docker.io/platformdemo]
  job -->|plan, register, follow deployment| nomad[Nomad]
  job -->|build and deploy tags| data[(Consul KV platform/data)]
  nomad -->|pull| reg
  nomad -->|service and urlprefix tags| cat[Consul catalog]
  cat --> fabio[Fabio]
```

1. `<env>-consul-data-import` checks out platform-conf (`platform/conf/global/conf_scm_url`), renders any `*.j2` and runs the yaml-to-consul image ([consul-data-import-pipeline.groovy](common/jobs/scm/consul-data-import-pipeline.groovy)).
2. `<env>-<service>-services-deploy` (or `<env>-<image>-images-build`) reads `scm_url`, `scm_branch` and `checkout_dir` from `platform/conf/<env>/<category>/<service>/`. It checks out that path, plus `builders/` from this repository into `.extra-builders`.
3. [compose-service-build-env.sh](builders/compose-service-build-env.sh) writes `.build-env` from Consul and `.build-secrets` from Vault. It reads, in order: `platform/conf/defaults`, `platform/conf/global`, `platform/conf/<env>/global`, the service's conf keys and the service's data keys. When a key appears more than once, the later value wins.
4. [compose-service-build.sh](builders/compose-service-build.sh) copies in the missing templates and renders every `*.j2` in the checkout with Ansible. It then runs `nomad job validate` and converts the job to JSON. Next come `docker compose build --no-cache` and a push to `<docker_registry_address>/<docker_registry_path>` with credentials from Vault. Last, it records `current_build_tag`.
5. [compose-service-deploy.sh](builders/compose-service-deploy.sh) opens an SSH tunnel to Nomad at `ssh_deploy_address`, plans, registers, waits for the deployment and records `current_deploy_tag`.
6. Nomad registers the service in Consul. Fabio picks up its `urlprefix-` tag; `S1GENERIC` defaults to `urlprefix-/<alias> strip=/<alias>`.

Jobs have no SCM triggers, so a push takes effect only when a job runs. The Job DSL, pipelines and builders are read from this repository's GitHub `master` at run time, so local edits count only once pushed.

## Environments

Both layouts come from the same Vagrantfile. Machines that `vagrant up` without arguments leaves out (sandbox, workstation) are defined only when named on the command line.

| VM | IP | Memory | Role |
|---|---|---|---|
| sandbox | 192.168.169.170 | 6000 MB | everything on one VM: factory-scope Jenkins, Consul and Nomad dev agents, Vault, Docker |
| origin | 192.168.169.171 | 1536 MB | Origin-Jenkins |
| factory | 192.168.169.172 | 3072 MB | Factory-Jenkins, Docker for image builds |
| prod | 192.168.169.173 | 1536 MB | Prod-Jenkins |
| server1, server2 | .181, .182 | 1024 MB each | Consul and Nomad servers, Vault |
| node1, node2 | .191, .192 | 2048 MB each | Nomad and Consul clients, Docker |
| workstation | 192.168.169.254 | 4000 MB | operator VM: Ansible, Docker, Consul/Nomad/Vault CLIs, Packer, Terraform, Terragrunt, zsh |

The Jenkins scopes share all scripts. A scope's `<scope>/.scope` sets its heap, plugins and setup scripts, and its seed job reads `<scope>/jobs/job-dsl` plus `common/jobs/job-dsl`.

- **origin** has `jenkins-factory-provision` and `jenkins-prod-provision`. It is needed only at inception or to rebuild Factory and Prod. Because it holds root SSH access to them, the intent is to keep it offline otherwise.
- **factory** handles everything non-prod. It defines the platform environments `sandbox`, `integration` and `qa` ([compose_service_job_dsl.groovy](factory/jobs/job-dsl/compose_service_job_dsl.groovy)); only `sandbox` has services so far.
- **prod** has the common jobs and the env-prod, env-training and env-beta views, but no build or deploy jobs yet.
- **All scopes** have the `ansible-target-*-provision` jobs, `ansible-target-os-update`, hourly and daily maintenance crons, and Vault token-renew and secret-update jobs.

A platform environment (`PLATFORM_ENVIRONMENT`) is a KV prefix `platform/conf/<env>/` and a job-name prefix. `sandbox` names both the one-VM layout and that environment. In the multi-VM layout, Factory-Jenkins deploys the `sandbox` environment to node1 and node2 through Nomad on server1.

In the sandbox, Consul and Nomad run in `-dev` mode (in memory), and Vault stores its data in Consul. Every `vagrant up` or `reload` reruns [extras/sandbox-always.sh](extras/sandbox-always.sh), which rebuilds KV, Vault and the platform jobs after a restart. In both layouts, [extras/vault-init.sh](extras/vault-init.sh) wipes and re-initializes Vault (one unseal key) whenever it finds Vault uninitialized or sealed. It then reseeds the secrets and the Jenkins token.

## Repository layout

```
Vagrantfile            VMs, IPs, memory; provisioners call extras/
extras/                *-bootstrap.sh (first up), *-always.sh (every up), consul-init.sh, vault-init.sh, sandbox-ssh-key.sh
ansible/               target-*.yml per machine role, roles/, os-update.yml
apl-wrapper.sh         ansible-playbook wrapper used by Vagrant and Jenkins
jenkins-query.sh       renders a groovy script with mo and runs it on Jenkins /scriptText
jenkins-setup.sh       runs the setup scripts listed in a scope file
origin/ factory/ prod/ .scope and Job DSL per Jenkins scope
common/                shared groovy setup scripts, Job DSL (group_all, group_clusters), pipelines (jobs/scm)
builders/              build/deploy scripts and Dockerfile, compose and Nomad job templates
services/              sources of the in-repo services: sys-fabio, sys-fluentd, sys-grafana, be-go-demo
policies/vault/        Vault policies: admin, operations, jenkins
```

## Quick start: sandbox

Prerequisites:
* VMware Workstation (Pro). The `vmware_desktop` provider also drives Fusion, which is untested.
* Vagrant (latest release), the Vagrant VMware Utility and the `vagrant-vmware-desktop` plugin. If the plugin is missing, the Vagrantfile installs it and exits; run the command again.
* 16GB RAM to run full platform: `vagrant up`
* 8GB RAM to run sandbox environment: `vagrant up sandbox`
* Internet access: jobs clone from GitHub and push images to Docker Hub.
* Box: `bento/rockylinux-10`. Other EL10 distributions should work but are untested.

```
vagrant up sandbox
```

The first `up` runs [extras/sandbox-bootstrap.sh](extras/sandbox-bootstrap.sh). It installs Ansible and jq and applies [ansible/target-sandbox.yml](ansible/target-sandbox.yml) locally. Then it configures Jenkins in factory scope and runs the seed job. Every `up` then runs [extras/sandbox-always.sh](extras/sandbox-always.sh), which:

1. seeds the bootstrap KV keys and initializes Vault if it is uninitialized or sealed;
2. builds the yaml-to-consul image;
3. imports platform-conf;
4. deploys sys-fluentd and sys-fabio.

Provisioning prints the Jenkins admin login and the endpoint URLs. Whenever it initializes Vault, it also prints the Vault tokens.

| Endpoint | URL |
|---|---|
| Jenkins | http://192.168.169.170:8080 |
| Consul UI and API | http://192.168.169.170:8500 |
| Nomad UI and API | http://192.168.169.170:4646 (iptables DNAT to the dev agent on 127.0.0.1) |
| Vault API | http://192.168.169.170:8200 |
| Fabio UI | http://192.168.169.170:9998 |
| Fabio HTTP routes | http://192.168.169.170:9999/echo/greeting, /grafana, /sonar |
| InfluxDB (Fabio TCP route) | 192.168.169.170:8086 |

To get the other services, run their deploy jobs from the `env-sandbox` view in Jenkins: `sandbox-be-java-echo-services-deploy`, `sandbox-be-go-demo-services-deploy`, `sandbox-sys-influxdb-services-deploy`, `sandbox-sys-grafana-services-deploy` and `sandbox-sys-sonar7-services-deploy`.

| Service | Source | Build / deploy profile | Exposed as |
|---|---|---|---|
| sys-fluentd | [services/sys-fluentd](services/sys-fluentd) | own Dockerfile and Nomad job | fluentd.service.consul:24224 |
| sys-fabio | [services/sys-fabio](services/sys-fabio) | own Dockerfile and Nomad job | 9998, 9999, 8086 |
| be-java-echo | spring-guides/gs-rest-service `complete` | maven-jdk25 / S1GENERIC, 3 instances | /echo |
| be-go-demo | [services/be-go-demo](services/be-go-demo) | golang / default | none (a sleeping worker) |
| sys-influxdb | influxdata/influxdata-docker `influxdb/1.13` | own Dockerfile / S1GENERIC | TCP 8086 |
| sys-grafana | [services/sys-grafana](services/sys-grafana) | own Dockerfile / S1GENERIC | /grafana |
| sys-sonar7 | SonarSource/docker-sonarqube `community-build` | own Dockerfile / S1GENERIC | /sonar |

The image jobs `sandbox-sys-py-yaml-to-consul-images-build` and `sandbox-sys-py-sonar-to-influxdb-images-build` build and push only.

## Adding a service

1. In platform-conf, add `import/platform-conf/sandbox/services/<name>.yml`:
   ```yaml
   import_path:    platform/conf/sandbox/services/<name>
   scm_url:        https://github.com/<org>/<repo>
   scm_branch:     "*/main"
   checkout_dir:   "."                 # or a subdirectory (sparse checkout)
   build_profile:  maven-jdk25         # only if the repo has no Dockerfile
   deploy_profile: S1GENERIC
   service_alias:  myapp               # Consul service name and route /myapp
   service_listen: 8080
   service_tags:   '[{\"value\":\"urlprefix-/myapp strip=/myapp\"}]'
   ```
   List values are JSON strings with escaped quotes, as in the existing files. They end up inside a double-quoted `export` in `.build-env`.
2. In this repository, add `<name>` to `sandbox.services` in [factory/jobs/job-dsl/compose_service_job_dsl.groovy](factory/jobs/job-dsl/compose_service_job_dsl.groovy). The list is not read from Consul yet.
3. Push both repositories. Then run `system-factory-job-seed`, `sandbox-consul-data-import` and `sandbox-<name>-services-deploy`.

For each of the three files, the pipeline takes the first of:
1. the file (or `<file>.j2`) in the service's `checkout_dir`;
2. `builders/<file>-<service name>.j2`;
3. `builders/<file>-<profile>.j2`.

| File | Key | Profiles in builders/ | When unset |
|---|---|---|---|
| Dockerfile | `build_profile` | `golang`, `gradle-jdk25`, `maven-jdk25` | no fallback: a repo without a Dockerfile must set one |
| docker-compose.yml | `compose_profile` | `default` | `default` |
| nomad-job.hcl | `deploy_profile` | `default`, `S1GENERIC` | `default` |

`default` (Nomad) runs the container with no port, health check or route, which suits workers. `S1GENERIC` adds a port and a Consul health check, plus a rolling update with `auto_revert`, fluentd logging and a Fabio route. Its keys include `service_count`, `service_listen` (8080), `service_memory` (500), `service_alias`, `service_tags`, `service_env`, `service_args`, `service_hc_proto` (tcp), `service_hc_path` (/health) and `service_hc_grace` (90s). See [builders/nomad-job.hcl-S1GENERIC.j2](builders/nomad-job.hcl-S1GENERIC.j2) for the rest. To use a secret, add `vault_secrets: '[\"<key>\"]'`, store it in Vault at `secret/operations/<key>` (job `vault-secret-update`), and reference it as `${<KEY>}`.

## Scripts

Run the first two inside the sandbox (`vagrant ssh sandbox`); `stdin` makes them prompt for the Jenkins password.

Run a Jenkins job and wait for its result:
```
cd /vagrant && source factory/.scope && JENKINS_ADDR=http://192.168.169.170:8080 JENKINS_ADMIN_PASS=stdin JENKINS_BUILD_JOB=sandbox-sys-grafana-services-deploy ./jenkins-query.sh common/jobs/build-simple-job.groovy
```

Reapply a scope's Jenkins configuration (plugins, admin user, seed job), then regenerate the jobs with the seed:
```
cd /vagrant && source factory/.scope && export JENKINS_ADDR=http://192.168.169.170:8080 JENKINS_ADMIN_PASS=stdin && ./jenkins-setup.sh && JENKINS_BUILD_JOB=system-factory-job-seed ./jenkins-query.sh common/jobs/build-simple-job.groovy
```

To run a specific ansible playbook on workstation, use:
```
cd /vagrant && ANSIBLE_TARGET="127.0.0.1" ANSIBLE_EXTRAVARS="{'service_bind_ip':'192.168.169.254'}" ./apl-wrapper.sh ansible/debug.yml
```

Read-only status of the lab from the host (running VMs, last vagrant run, Jenkins jobs, Nomad, Consul, sandbox routes, repos):
```
bash .claude/tools/status.sh
```

End-to-end test of the sandbox provisioning in a Rocky Linux 10 container (Git Bash or Linux, needs docker, internet and platform-conf checked out next to this repo):
```
bash .claude/tests/20261217-el10-update.sh all
```

## Design decisions

- The development sandbox is local, in Vagrant. The planned environments are integration, qa (for performance testing) and prod.
- Builds run in multi-stage Dockerfiles, not in toolchains installed on Jenkins. Code quality, coverage and unit tests belong in the Dockerfile, because they are language specific.
- Configuration is rendered into the image and the Nomad job at build time, to keep dev/prod parity.
- Rolling updates with proper health checks, rather than canary or blue/green.
- No autoscaling: keep a baseline and scale proactively based on usage patterns.
- Log indexing and search, monitoring, persistence (databases, queues, CDN, mail) and DDoS protection are consumed as services and not run on the platform. Services are stateless ([12factor.net](https://12factor.net)).
- Consul and Vault are not locked down, because security needs differ per deployment.

## Not done

- Prod-Jenkins has no build or deploy jobs; `integration` and `qa` have no services.
- The service list in the Job DSL is hard-coded.
- Archives and backups are not stored anywhere. The Jenkins job backup is a tar in /tmp, used only during setup.
- Sensitive values are not masked in console output.

## Known issues

- **VMware Workstation 26:** the Vagrant VMware Utility reads VMware's registry only in the 32-bit view, which Workstation 26 does not write ([hashicorp/vagrant-vmware-desktop#177](https://github.com/hashicorp/vagrant-vmware-desktop/issues/177)). As a result it cannot find Workstation or a free vmnet slot ("Failed to create new device"). Until this is fixed upstream, the keys it reads must exist as a copy under `HKLM\SOFTWARE\WOW6432Node\VMware, Inc.`.
- **vmnet without a host IP:** the host-only vmnet created for 192.168.169.0/24 can come up without a host address, which leaves the VMs unreachable from the host. Set a static 192.168.169.1/24 on the matching "VMware Network Adapter VMnetN".
- **Old boxes:** if package installs or network setup fail on an aged box, update it and reprovision: `vagrant ssh sandbox -c 'sudo dnf -y update' && vagrant reload sandbox --provision`.

## License

GPL-3.0, see [LICENSE](LICENSE).
