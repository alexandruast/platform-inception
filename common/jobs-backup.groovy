import jenkins.model.Jenkins
def p = new ProcessBuilder(
  'sh',
  '-c',
  'cd {{JENKINS_HOME}} || exit 2; tar -cpf /tmp/jenkins_backup.tar --exclude="config.xml" --exclude="*_ws-cleanup_*" --one-file-system $(ls -d ./jobs ./workspace 2>/dev/null)'
).redirectErrorStream(true).start()
def out = p.text
if (p.waitFor() > 1) {
  throw new Exception("jobs backup failed: ${out}")
}
println out
