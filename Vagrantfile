# -*- mode: ruby -*-
# vi: set ft=ruby :

ENV["LC_ALL"] = "en_US.UTF-8"

required_plugins = ["vagrant-vmware-desktop"]

ci_admin_pass = "welcome1"

box = "bento/rockylinux-10"

# memory (MB), from RSS measured on Rocky 10: Jenkins = -Xmx (*/.scope) + ~150, vault ~500, consul/nomad ~110 each,
# docker ~140, OS ~250; plus ansible/dnf while provisioning, docker builds (factory), nomad workloads (nodes)
ci_origin = {
  :hostname => "origin",
  :ip => "192.168.169.171",
  :box => box,
  :memory => 1536,
  :cpus => 1
}

ci_factory = {
  :hostname => "factory",
  :ip => "192.168.169.172",
  :box => box,
  :memory => 3072,
  :cpus => 2
}

ci_prod = {
  :hostname => "prod",
  :ip => "192.168.169.173",
  :box => box,
  :memory => 1536,
  :cpus => 1
}

nomad_servers = [
  {
    :hostname => "server1",
    :ip => "192.168.169.181",
    :box => box,
    :memory => 1024,
    :cpus => 1
  },
  {
    :hostname => "server2",
    :ip => "192.168.169.182",
    :box => box,
    :memory => 1024,
    :cpus => 1
  }
]

compute_nodes = [
  {
    :hostname => "node1",
    :ip => "192.168.169.191",
    :box => box,
    :memory => 2048,
    :cpus => 2
  },
  {
    :hostname => "node2",
    :ip => "192.168.169.192",
    :box => box,
    :memory => 2048,
    :cpus => 2
  }
]

sandbox = {
  :hostname => "sandbox",
  :ip => "192.168.169.170",
  :box => box,
  :memory => 6000,
  :cpus => 2
}

workstation = {
  :hostname => "workstation",
  :ip => "192.168.169.254",
  :box => box,
  :memory => 4000,
  :cpus => 2
}

missing_plugins = required_plugins.reject { |p| Vagrant.has_plugin?(p) }
unless missing_plugins.empty?
  system "vagrant plugin install #{missing_plugins.join(' ')}"
  puts "Installed new Vagrant plugins. Please re-run your last command!"
  exit 1
end

rhel_subscription_username = 'none'
rhel_subscription_password = 'none'

if box.include? "rhel"
  if ARGV[0] == "up" or ARGV[0] == "provision"
    puts "Red Hat Enterprise Linux requires RHN subscription."
    print "Press ENTER within 5 seconds to enter credentials."

    timeout_seconds = 5

    loop_a = Thread.new do
      Thread.current["key_pressed"] = false
      STDIN.noecho(&:gets).chomp
      Thread.current["key_pressed"] = true
    end

    loop_b = Thread.new do
      start_time = Time.now.to_f.to_int
      current_time = start_time
      progress_time = start_time
      while current_time - start_time < timeout_seconds do
        break if !loop_a.alive?
        current_time = Time.now.to_f.to_int
        if progress_time != current_time
          print '.'
          progress_time = current_time
        end
      end
      print "\n"
    end

    loop_b.join
    loop_a.exit
    loop_a.join

    if loop_a["key_pressed"]
      print "RHN username:"
      rhel_subscription_username = STDIN.gets.chomp
      print "RHN passsword:"
      rhel_subscription_password = STDIN.gets.chomp
    end
  end
end

bootstrap = <<SCRIPT
#!/usr/bin/env bash
set -eEo pipefail
trap 'RC=$?; echo [error] exit code $RC running $BASH_COMMAND; exit $RC' ERR
if which subscription-manager; then
  if ! sudo subscription-manager status 2>/dev/null; then
    sudo subscription-manager register --username=#{rhel_subscription_username.strip} --password=#{rhel_subscription_password.strip} --auto-attach --force
  fi
fi
SCRIPT

Vagrant.configure(2) do |config|
  
  [ci_factory,ci_prod].each do |machine|
    config.vm.define machine[:hostname] do |node|
      node.vm.box = machine[:box]
      node.vm.hostname = machine[:hostname]
      node.vm.provider "vmware_desktop" do |v|
        v.linked_clone = true
        v.vmx["memsize"] = machine[:memory].to_s
        v.vmx["numvcpus"] = machine[:cpus].to_s
      end  
      node.vm.network "private_network", ip: machine[:ip]
      node.vm.provision "shell", path: "./extras/sandbox-ssh-key.sh", privileged: false
      node.vm.provision "shell", inline: bootstrap, privileged: false
      node.trigger.before :destroy do |trigger|
        trigger.on_error = :continue
        begin
          trigger.run_remote = { inline: "if which subscription-manager; then sudo subscription-manager unregister; fi" } if box.include? "rhel"
        rescue
          puts "If something went wrong, please remove the vm manually from https://access.redhat.com/management/subscriptions"
        end
      end
    end
  end
  
  nomad_servers.each do |machine|
    config.vm.define machine[:hostname] do |node|
      node.vm.box = machine[:box]
      node.vm.hostname = machine[:hostname]
      node.vm.provider "vmware_desktop" do |v|
        v.linked_clone = true
        v.vmx["memsize"] = machine[:memory].to_s
        v.vmx["numvcpus"] = machine[:cpus].to_s
      end  
      node.vm.network "private_network", ip: machine[:ip]
      node.vm.provision "shell", path: "./extras/sandbox-ssh-key.sh", privileged: false
      node.vm.provision "shell", inline: bootstrap, privileged: false
      node.trigger.before :destroy do |trigger|
        trigger.on_error = :continue
        begin
          trigger.run_remote = { inline: "if which subscription-manager; then sudo subscription-manager unregister; fi" } if box.include? "rhel"
        rescue
          puts "If something went wrong, please remove the vm manually from https://access.redhat.com/management/subscriptions"
        end
      end
    end
  end
  
  compute_nodes.each do |machine|
    config.vm.define machine[:hostname] do |node|
      node.vm.box = machine[:box]
      node.vm.hostname = machine[:hostname]
      node.vm.provider "vmware_desktop" do |v|
        v.linked_clone = true
        v.vmx["memsize"] = machine[:memory].to_s
        v.vmx["numvcpus"] = machine[:cpus].to_s
      end  
      node.vm.network "private_network", ip: machine[:ip]
      node.vm.provision "shell", path: "./extras/sandbox-ssh-key.sh", privileged: false
      node.vm.provision "shell", inline: bootstrap, privileged: false
      node.trigger.before :destroy do |trigger|
        trigger.on_error = :continue
        begin
          trigger.run_remote = { inline: "if which subscription-manager; then sudo subscription-manager unregister; fi" } if box.include? "rhel"
        rescue
          puts "If something went wrong, please remove the vm manually from https://access.redhat.com/management/subscriptions"
        end
      end
    end
  end
  
  config.vm.define "origin" do |node|
    node.vm.box = ci_origin[:box]
    node.vm.hostname = ci_origin[:hostname]
    node.vm.provider "vmware_desktop" do |v|
        v.linked_clone = true
        v.vmx["memsize"] = ci_origin[:memory].to_s
        v.vmx["numvcpus"] = ci_origin[:cpus].to_s
    end
    node.vm.network "private_network", ip: ci_origin[:ip]
    node.vm.provision "shell", path: "./extras/sandbox-ssh-key.sh", privileged: false
    node.vm.provision "shell", inline: bootstrap, privileged: false
    node.vm.provision "shell" do |s|
      s.path = "./extras/origin-bootstrap.sh"
      s.privileged = false
      s.args = [
        ci_admin_pass,
        ci_origin.to_json.to_s,
        ci_factory.to_json.to_s,
        ci_prod.to_json.to_s,
        nomad_servers.to_json.to_s,
        compute_nodes.to_json.to_s
      ]
    end
    node.vm.provision "shell", run: "always" do |s|
      s.path = "./extras/origin-always.sh"
      s.privileged = false
      s.args = [
        ci_admin_pass,
        ci_origin.to_json.to_s,
        ci_factory.to_json.to_s,
        ci_prod.to_json.to_s,
        nomad_servers.to_json.to_s
      ]
    end
    node.trigger.before :destroy do |trigger|
      trigger.on_error = :continue
      begin
        trigger.run_remote = { inline: "if which subscription-manager; then sudo subscription-manager unregister; fi" } if box.include? "rhel"
      rescue
        puts "If something went wrong, please remove the vm manually from https://access.redhat.com/management/subscriptions"
      end
    end
  end
  if ARGV[0] == "destroy" or ARGV[0] == "halt" or ARGV.include?("sandbox")
    config.vm.define "sandbox" do |node|
      node.vm.box = sandbox[:box]
      node.vm.hostname = sandbox[:hostname]
      node.vm.provider "vmware_desktop" do |v|
          v.linked_clone = true
          v.vmx["memsize"] = sandbox[:memory].to_s
          v.vmx["numvcpus"] = sandbox[:cpus].to_s
      end
      node.vm.network "private_network", ip: sandbox[:ip]
      node.vm.provision "shell", path: "./extras/sandbox-ssh-key.sh", privileged: false
      node.vm.provision "shell", inline: bootstrap, privileged: false
      node.vm.provision "shell" do |s|
        s.path = "./extras/sandbox-bootstrap.sh"
        s.privileged = false
        s.args = [
          ci_admin_pass,
          sandbox[:ip]
        ]
      end
      node.vm.provision "shell", run: "always" do |s|
        s.path = "./extras/sandbox-always.sh"
        s.privileged = false
        s.args = [
          ci_admin_pass,
          sandbox[:ip]
        ]
      end
      node.trigger.before :destroy do |trigger|
        trigger.on_error = :continue
        begin
          trigger.run_remote = { inline: "if which subscription-manager; then sudo subscription-manager unregister; fi" } if box.include? "rhel"
        rescue
          puts "If something went wrong, please remove the vm manually from https://access.redhat.com/management/subscriptions"
        end
      end
    end
  end
  if ARGV[0] == "destroy" or ARGV[0] == "halt" or ARGV.include?("workstation")
    config.vm.define "workstation" do |node|
      node.vm.box = workstation[:box]
      node.vm.hostname = workstation[:hostname]
      node.vm.provider "vmware_desktop" do |v|
          v.linked_clone = true
          v.vmx["memsize"] = workstation[:memory].to_s
          v.vmx["numvcpus"] = workstation[:cpus].to_s
      end
      node.vm.network "private_network", ip: workstation[:ip]
      node.vm.provision "shell", path: "./extras/sandbox-ssh-key.sh", privileged: false
      node.vm.provision "shell", inline: bootstrap, privileged: false
      node.vm.provision "shell" do |s|
        s.path = "./extras/workstation-bootstrap.sh"
        s.privileged = false
        s.args = [
          workstation[:ip]
        ]
      end
      node.trigger.before :destroy do |trigger|
        trigger.on_error = :continue
        begin
          trigger.run_remote = { inline: "if which subscription-manager; then sudo subscription-manager unregister; fi" } if box.include? "rhel"
        rescue
          puts "If something went wrong, please remove the vm manually from https://access.redhat.com/management/subscriptions"
        end
      end
    end
  end
end

