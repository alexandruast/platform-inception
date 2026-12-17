import jenkins.model.Jenkins
def p = new ProcessBuilder(
  'sh',
  '-c',
  'tar -xpf /tmp/jenkins_backup.tar -C {{JENKINS_HOME}} --numeric-owner'
).redirectErrorStream(true).start()
def out = p.text
if (p.waitFor() != 0) {
  throw new Exception("jobs restore failed: ${out}")
}
println out
