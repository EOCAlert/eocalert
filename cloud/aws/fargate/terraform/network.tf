# The install's own private network (a VPC): two public subnets for the app, and two
# private ones for the database. AWS wants two of each, in different data centers.

# The data centers (availability zones) in the region.
data "aws_availability_zones" "available" {
  state = "available"

  # Only the ones every account can use, without asking for them.
  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

resource "aws_vpc" "eocalert" {
  cidr_block           = "10.0.0.0/16" # its private addresses: 10.0.anything
  enable_dns_hostnames = true

  tags = { Name = "eocalert" } # the name the AWS console shows
}

# --- Public: for the app ---

resource "aws_subnet" "public" {
  count = 2

  vpc_id            = aws_vpc.eocalert.id
  availability_zone = data.aws_availability_zones.available.names[count.index]
  cidr_block        = "10.0.${count.index}.0/24" # 10.0.0.x and 10.0.1.x

  tags = { Name = "eocalert-public-${count.index + 1}" }
}

# The network's door to the internet.
resource "aws_internet_gateway" "eocalert" {
  vpc_id = aws_vpc.eocalert.id

  tags = { Name = "eocalert" }
}

# What makes a subnet public: its traffic for the internet goes to that door.
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.eocalert.id

  route {
    cidr_block = "0.0.0.0/0" # everywhere else
    gateway_id = aws_internet_gateway.eocalert.id
  }

  tags = { Name = "eocalert-public" }
}

resource "aws_route_table_association" "public" {
  count = 2

  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

# --- Private: for the database ---

# With no route to the internet, nothing outside can reach them.
resource "aws_subnet" "private" {
  count = 2

  vpc_id            = aws_vpc.eocalert.id
  availability_zone = data.aws_availability_zones.available.names[count.index]
  cidr_block        = "10.0.${count.index + 10}.0/24" # 10.0.10.x and 10.0.11.x

  tags = { Name = "eocalert-private-${count.index + 1}" }
}

# --- Firewall rules: who may connect to what ---
# A security group is a firewall around whatever is in it. It lets nothing in or out,
# except what its rules allow.

resource "aws_security_group" "app" {
  name        = "eocalert-app"
  description = "The app"
  vpc_id      = aws_vpc.eocalert.id
}

# The app may connect to anything, such as the database and AWS's own services.
resource "aws_vpc_security_group_egress_rule" "app" {
  security_group_id = aws_security_group.app.id
  cidr_ipv4         = "0.0.0.0/0" # everywhere
  ip_protocol       = "-1"        # any kind of connection
}

resource "aws_security_group" "database" {
  name        = "eocalert-database"
  description = "The database"
  vpc_id      = aws_vpc.eocalert.id
}

# Only the app may connect to the database, on Postgres's port.
resource "aws_vpc_security_group_ingress_rule" "database" {
  security_group_id            = aws_security_group.database.id
  referenced_security_group_id = aws_security_group.app.id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}
