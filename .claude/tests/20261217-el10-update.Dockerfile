# Rocky Linux 10 systemd image standing in for the Vagrant box (bento/rockylinux-10).
# Built and run by 20261217-el10-update.sh; needs --privileged --cgroupns=host.
FROM rockylinux/rockylinux:10
# NetworkManager (installed later by the base role) must leave the container's docker-managed eth0 alone
RUN dnf -q -y install systemd sudo openssh-server openssh-clients procps-ng iproute hostname which findutils tar \
 && dnf clean all \
 && mkdir -p /etc/NetworkManager/conf.d \
 && printf '[keyfile]\nunmanaged-devices=*\n' > /etc/NetworkManager/conf.d/99-unmanaged.conf \
 && useradd -m vagrant \
 && echo 'vagrant ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/vagrant \
 && rm -f /etc/systemd/system/ctrl-alt-del.target \
 && systemctl mask systemd-logind.service getty.target console-getty.service ctrl-alt-del.target \
 && systemctl enable sshd
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
